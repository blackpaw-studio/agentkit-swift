import Testing
import Foundation
@testable import AgentKit

// The app is killed while the agent works. What the agent wrote before the kill stays the agent's, and what the user
// changed is still reported, whether the request is continued or a new message is typed over it.

private let changeNote = "Files changed by the user since your last turn: "
private let model = "claude-opus-5-5"
private let answers = [AgentAnswer(questionID: "q1", choice: "Dark")]

private struct InstantBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

/// A builder that hangs in its first build until it is let go: the call the app is killed in.
private actor HangingBuilder: AgentBuilding {
    private var isHanging = false
    private var isLetGo = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func build(projectID: UUID) async -> AgentBuildResult {
        guard !isLetGo else { return .succeeded }
        isHanging = true
        arrival?.resume()
        arrival = nil
        await withCheckedContinuation { release = $0 }
        return .succeeded
    }

    func untilHanging() async {
        if !isHanging { await withCheckedContinuation { arrival = $0 } }
    }

    func letGo() {
        isLetGo = true
        release?.resume()
        release = nil
    }
}

/// A package manager whose host writes the added package into one of the project's root files.
private struct RootFilePackages: AgentPackageManaging {
    let file: URL
    func add(url: String, version: String?, progress: @escaping @Sendable (PackageProgress) -> Void) async throws -> InstalledPackage {
        try Data("packages: [WordKit]".utf8).write(to: file)
        return installedPackage("WordKit")
    }
    func remove(name: String) async throws { try Data("packages: []".utf8).write(to: file) }
    func list(imports: Set<String>) async throws -> [InstalledPackage] { [] }
}

/// The user's edits during a request, by the model's reply they come just before (from 1).
private typealias UserEdits = [Int: @MainActor @Sendable () throws -> Void]

/// Plays a script, with the user editing files between the turns.
private struct EditedMeanwhile: AgentBackend {
    let script: ScriptedBackend
    let userEdits: UserEdits
    func turn(system: String, messages: [AgentMessage], tools: [ToolSpec],
              onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn {
        try await userEdits[script.requests.count + 1]?()
        return try await script.turn(system: system, messages: messages, tools: tools, onDelta: onDelta)
    }
}

private func call(_ id: String, _ name: String, _ json: String) -> ContentBlock {
    .toolUse(id: id, name: name, input: try? JSONValue.parse(json), rawInput: json)
}
private func write(_ name: String, _ contents: String = "// agent") -> ContentBlock {
    call("write \(name)", "write_file", #"{"name":"\#(name)","contents":"\#(contents)"}"#)
}
private func edit(_ name: String, _ old: String, _ new: String) -> ContentBlock {
    call("edit \(name)", "edit_file", #"{"name":"\#(name)","edits":[{"old_text":"\#(old)","new_text":"\#(new)","replace_all":false}]}"#)
}
private func delete(_ name: String) -> ContentBlock { call("delete \(name)", "delete_file", #"{"name":"\#(name)"}"#) }
private let build = call("build", "build", "{}")
private let look = call("look", "list_files", "{}")
private let ask = call("ask", "ask_user",
                       #"{"questions":[{"id":"q1","question":"Theme?","options":["Light","Dark"],"allow_text":false}]}"#)
private func tools(_ blocks: [ContentBlock]) -> ScriptedBackend.Step {
    .turn(AgentTurn(content: blocks, stopReason: .toolUse, usage: TokenUsage(), servedModel: model))
}
private let done: ScriptedBackend.Step =
    .turn(AgentTurn(content: [.text("Done.")], stopReason: .endTurn, usage: TokenUsage(), servedModel: model))

/// What the user does with the interrupted request once the app is open again.
enum AfterRelaunch: CaseIterable, Sendable { case continues, typesOver }

/// How a request ends: in a kill, picked up one way or the other, or by finishing.
enum Ending: CaseIterable, Sendable { case killedThenContinued, killedThenTypedOver, finished }

@MainActor
private struct Rig {
    let store: ProjectStore
    let project: Project
    var threadURL: URL { AgentChat.threadURL(store: store, projectID: project.id) }

    init(rootFiles: [RootFile] = []) throws {
        store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("KilledEdits-\(UUID().uuidString)"),
                             rootFiles: rootFiles)
        project = try store.create(name: "T")
    }

    /// A rig whose chat has finished a request, so later ones have something to compare the files with.
    static func afterOneRequest(rootFiles: [RootFile] = [], files: [String: String] = [:]) async throws -> Rig {
        let rig = try Rig(rootFiles: rootFiles)
        for (name, contents) in files { try rig.userWrites(name, contents) }
        try await rig.chat([done]).chat.send("First", model: model)
        return rig
    }

    /// A chat on the project as it is on disk. A second one on the same rig is the app opened again.
    func chat(_ steps: [ScriptedBackend.Step], builder: any AgentBuilding = InstantBuilder(),
              packages: (any AgentPackageManaging)? = nil,
              userEdits: UserEdits = [:]) -> (chat: AgentChat, backend: ScriptedBackend) {
        let backend = ScriptedBackend(steps)
        return (AgentChat(store: store, projectID: project.id, builder: builder, isKnownSymbol: { _ in true },
                          backend: { _ in EditedMeanwhile(script: backend, userEdits: userEdits) }, packages: packages), backend)
    }

    func url(_ name: String) -> URL { store.directory(project.id).appendingPathComponent(name) }

    func userWrites(_ name: String, _ contents: String = "// user") throws {
        if name.hasPrefix("Tests/") {
            try store.write(path: name, contents: contents, in: project.id)
        } else if !name.hasSuffix(".swift") {
            try Data(contents.utf8).write(to: url(name))
        } else if try store.load(project.id).fileOrder.contains(name) {
            try store.write(file: name, contents: contents, in: project.id)
        } else {
            _ = try store.addFile(project.id, name: name, contents: contents)
        }
    }

    /// Sends a request whose last turn makes `calls` and then hangs in a build, and kills the app there. `earlier` are
    /// the turns before it, and `meanwhile` is what the user does during the build.
    func killDuringBuild(after calls: [ContentBlock], earlier: [ScriptedBackend.Step] = [],
                         packages: (any AgentPackageManaging)? = nil, userEdits: UserEdits = [:],
                         meanwhile: () throws -> Void = {}) async throws {
        let builder = HangingBuilder()
        let (chat, backend) = chat(earlier + [tools(calls + [build])], builder: builder, packages: packages, userEdits: userEdits)
        let request = Task { try await chat.send("Second", model: model) }
        await builder.untilHanging()
        #expect(backend.requests.count == earlier.count + 1, "it hangs in the last turn's build")
        try meanwhile()
        try await kill(chat, running: request) { await builder.letGo() }
    }

    /// Runs a request whose turns make `turns`' calls, the last of them followed by a build, and ends it as `ending`
    /// says. Returns what the notes in the next message name, and in the one after it.
    func notesInTheNextTwoMessages(after ending: Ending, turns: [[ContentBlock]], packages: (any AgentPackageManaging)? = nil,
                                   userEdits: UserEdits = [:]) async throws -> [[String]] {
        let next: String
        switch ending {
        case .killedThenContinued, .killedThenTypedOver:
            try await killDuringBuild(after: turns.last ?? [], earlier: turns.dropLast().map(tools), packages: packages,
                                      userEdits: userEdits)
            next = try await messageAfterRelaunch(ending == .killedThenContinued ? .continues : .typesOver)
        case .finished:
            let (chat, backend) = chat(turns.map(tools) + [tools([build]), done, done], packages: packages, userEdits: userEdits)
            #expect(try await chat.send("Second", model: model).outcome == "succeeded")
            next = try await nextMessage(from: chat, backend)
        }
        let (later, backend) = chat([done])
        return [notes(in: next), notes(in: try await nextMessage(from: later, backend))]
    }

    /// Starts a request with `start` and kills the app while it waits for the model's first reply.
    func killBeforeAReply(_ start: @escaping @MainActor (AgentChat) async throws -> Void) async throws {
        let (chat, backend) = chat([.hang])
        try chat.load()
        let request = Task { try await start(chat) }
        while backend.requests.isEmpty { await Task.yield() }
        try await kill(chat, running: request)
    }

    /// Leaves on disk what the chat has saved by now, and lets the dead app's task end so nothing stays suspended.
    func kill<T: Sendable>(_ chat: AgentChat, running request: Task<T, any Error>, unblock: () async -> Void = {}) async throws {
        let saved = try Data(contentsOf: threadURL)
        chat.cancel()
        await unblock()
        _ = try? await request.value
        try saved.write(to: threadURL)
    }

    /// Opens the app again after a kill and picks the chat up; returns the first message the model then gets.
    func messageAfterRelaunch(_ how: AfterRelaunch) async throws -> String {
        let (chat, backend) = chat([done])
        try chat.load()
        #expect(chat.interrupted != nil)
        switch how {
        case .continues: try await chat.continueInterrupted()
        case .typesOver: try await chat.send("Third", model: model)
        }
        return try lastMessage(backend.requests.first)
    }

    /// The message the next request sends.
    func nextMessage(from chat: AgentChat, _ backend: ScriptedBackend) async throws -> String {
        try await chat.send("Next", model: model)
        return try lastMessage(backend.requests.last)
    }

    func lastMessage(_ request: ScriptedBackend.Request?) throws -> String {
        try #require(request?.messages.last).content
            .compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n\n")
    }
}

/// The files each change note in `message` names, a note per element.
private func notes(in message: String) -> [String] {
    message.split(separator: "\n").filter { $0.hasPrefix(changeNote) }.map { String($0.dropFirst(changeNote.count)) }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct AgentChatKilledEditsTests {
    // MARK: The agent's own edits

    @Test func aFileTheAgentWroteBeforeTheKillIsNotReportedOnContinue() async throws {
        let rig = try await Rig.afterOneRequest()
        try await rig.killDuringBuild(after: [write("ContentView.swift")])
        #expect(try await notes(in: rig.messageAfterRelaunch(.continues)) == [])
    }

    @Test(arguments: AfterRelaunch.allCases)
    func noKindOfFileTheAgentChangedIsReported(how: AfterRelaunch) async throws {
        let rig = try await Rig.afterOneRequest(rootFiles: [settings], files: [
            "Gone.swift": "// a", "Tests/OldTests.swift": "// a", "Tests/GoneTests.swift": "// a", "Settings.json": "a",
        ])
        try await rig.killDuringBuild(after: [write("ContentView.swift"), write("New.swift"), delete("Gone.swift"),
                                              edit("Tests/OldTests.swift", "a", "b"),
                                              write("Tests/NewTests.swift"), delete("Tests/GoneTests.swift"), write("Settings.json")])
        #expect(try rig.store.read(path: "Tests/OldTests.swift", in: rig.project.id) == "// b")
        #expect(try rig.store.load(rig.project.id).fileOrder.contains("Gone.swift") == false)
        #expect(try await notes(in: rig.messageAfterRelaunch(how)) == [])
    }

    @Test(arguments: AfterRelaunch.allCases)
    func aFileTheAgentWroteInAnEarlierTurnIsNotReported(how: AfterRelaunch) async throws {
        let rig = try await Rig.afterOneRequest()
        try await rig.killDuringBuild(after: [], earlier: [tools([write("ContentView.swift")])])
        #expect(try await notes(in: rig.messageAfterRelaunch(how)) == [])
    }

    @Test(arguments: AfterRelaunch.allCases)
    func aRootFileRewrittenForAPackageTheAgentAddedIsNotReported(how: AfterRelaunch) async throws {
        let rig = try await Rig.afterOneRequest(rootFiles: [manifest], files: ["Packages.yml": "packages: []"])
        try await rig.killDuringBuild(after: [addPackage],
                                      packages: RootFilePackages(file: rig.url("Packages.yml")))
        #expect(try String(contentsOf: rig.url("Packages.yml"), encoding: .utf8) == "packages: [WordKit]")
        #expect(try await notes(in: rig.messageAfterRelaunch(how)) == [])
    }

    // MARK: The user's edits

    @Test(arguments: AfterRelaunch.allCases)
    func whatTheUserChangedDuringTheRunOrAfterTheKillIsReported(how: AfterRelaunch) async throws {
        let rig = try await Rig.afterOneRequest(files: ["Gone.swift": "// a"])
        try await rig.killDuringBuild(after: [write("ContentView.swift"), write("New.swift")], meanwhile: {
            try rig.userWrites("ContentView.swift", "// agent, then the user")
            try rig.userWrites("Tests/UserTests.swift")
        })
        try rig.userWrites("App.swift")
        _ = try rig.store.deleteFile(rig.project.id, name: "Gone.swift")
        #expect(try await notes(in: rig.messageAfterRelaunch(how))
                == ["App.swift, ContentView.swift, Tests/UserTests.swift, Gone.swift (deleted)"])
    }

    /// The first request has nothing before it to compare with, so what counts is what changed since it was sent.
    @Test(arguments: AfterRelaunch.allCases)
    func theUsersEditsAreToldFromTheAgentsInAFirstRequestToo(how: AfterRelaunch) async throws {
        let rig = try Rig()
        try await rig.killDuringBuild(after: [write("ContentView.swift")])
        try rig.userWrites("App.swift")
        #expect(try await notes(in: rig.messageAfterRelaunch(how)) == ["App.swift"])
    }

    @Test func whatTheUserChangedBeforeTheAgentAskedIsReportedWithTheAnswer() async throws {
        let rig = try await Rig.afterOneRequest()
        try await killWhileAsking(rig, userWrites: "App.swift")
        let (chat, backend) = rig.chat([done])
        try chat.load()
        try await chat.answer(answers)
        #expect(try notes(in: rig.lastMessage(backend.requests.first)) == ["App.swift"])
    }

    @Test func whatTheUserChangedIsReportedAfterAReloadedQuestionIsCancelled() async throws {
        let rig = try await Rig.afterOneRequest()
        try await killWhileAsking(rig, userWrites: "App.swift")
        try rig.userWrites("Closed.swift")
        let (chat, backend) = rig.chat([done])
        try chat.load()
        chat.cancel()
        #expect(try await notes(in: rig.nextMessage(from: chat, backend)) == ["App.swift, Closed.swift"])
    }

    @Test func whatTheUserChangedDuringARunThatFinishesIsReportedNext() async throws {
        let rig = try await Rig.afterOneRequest()
        let builder = HangingBuilder()
        let (chat, backend) = rig.chat([tools([write("ContentView.swift"), build]), done, done], builder: builder)
        let request = Task { try await chat.send("Second", model: model) }
        await builder.untilHanging()
        try rig.userWrites("App.swift")
        await builder.letGo()
        #expect(try await request.value.outcome == "succeeded")
        #expect(try await notes(in: rig.nextMessage(from: chat, backend)) == ["App.swift"])
    }

    /// A request in which the agent writes a file, the user writes `name` during the build, and the agent then asks: the
    /// app is killed while the question is up.
    private func killWhileAsking(_ rig: Rig, userWrites name: String) async throws {
        let builder = HangingBuilder()
        let chat = rig.chat([tools([write("ContentView.swift"), build]), tools([ask])], builder: builder).chat
        let request = Task { try await chat.send("Second", model: model) }
        await builder.untilHanging()
        try rig.userWrites(name)
        await builder.letGo()
        while chat.pendingAsk == nil { await Task.yield() }
        try await rig.kill(chat, running: request)
    }

    // MARK: A note the model never answered

    @Test(arguments: AfterRelaunch.allCases)
    func aNoteWhoseRequestWasKilledBeforeAReplyReachesTheModelOnce(how: AfterRelaunch) async throws {
        let rig = try await Rig.afterOneRequest()
        try rig.userWrites("App.swift")
        try await rig.killBeforeAReply { try await $0.send("Second", model: model) }
        let message = try await rig.messageAfterRelaunch(how)
        #expect(notes(in: message) == ["App.swift"])
        #expect(message.contains("Second") == (how == .continues))
    }

    @Test(arguments: AfterRelaunch.allCases)
    func theNoteOutlivesTheAgentsWritesInTheTurnThatWasLost(how: AfterRelaunch) async throws {
        let rig = try await Rig.afterOneRequest()
        try rig.userWrites("App.swift")
        try await rig.killDuringBuild(after: [write("ContentView.swift"), write("App.swift")])
        #expect(try await notes(in: rig.messageAfterRelaunch(how)) == ["App.swift"])
    }

    @Test func aNoteAddedOnContinueOutlivesASecondKill() async throws {
        let rig = try await Rig.afterOneRequest()
        try rig.userWrites("App.swift")
        try await rig.killBeforeAReply { try await $0.send("Second", model: model) }
        try rig.userWrites("ContentView.swift")
        try await rig.killBeforeAReply { try await $0.continueInterrupted() }
        let message = try await rig.messageAfterRelaunch(.typesOver)
        #expect(notes(in: message) == ["App.swift", "ContentView.swift"])
        #expect(!message.contains("Second"), "the prompt that was given up isn't sent again")
    }

    @Test func aNoteOutlivesARequestThatFailedAndWasKilledInItsRetry() async throws {
        let rig = try await Rig.afterOneRequest()
        try rig.userWrites("App.swift")
        let failing = rig.chat([.failure(AgentError.http(status: 500, body: "server broke"))]).chat
        #expect(try await failing.send("Second", model: model).outcome == "api_error")
        try await rig.killBeforeAReply { try await $0.retryFailed() }
        #expect(try await notes(in: rig.messageAfterRelaunch(.typesOver)) == ["App.swift"])
    }

    // MARK: The saved file

    /// Killed after the file was written and before the chat noted it: the model hears of a change, so it reads the file
    /// again, instead of a change going unmentioned.
    @Test func aKillBetweenTheWriteAndItsRecordReportsTheFile() async throws {
        let rig = try await Rig.afterOneRequest()
        try await rig.killBeforeAReply { try await $0.send("Second", model: model) }
        try rig.userWrites("ContentView.swift", "// agent")
        #expect(try await notes(in: rig.messageAfterRelaunch(.continues)) == ["ContentView.swift"])
    }

    /// The keys 0.4.1 writes: a chat killed mid-run can still be opened by it.
    @Test func aChatKilledMidRunHasNoKeyAnEarlierVersionDoesNotKnow() async throws {
        let rig = try await Rig.afterOneRequest()
        try await rig.killDuringBuild(after: [write("ContentView.swift")])
        let saved = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: rig.threadURL)) as? [String: Any])
        #expect(Set(saved.keys) == ["schema", "model", "provider", "messages", "requests", "baselineHashes", "contextTokens",
                                    "nextSnapshot", "testBaselineHashes", "openRequest", "prefix", "buildSettings"])
        let open = try #require(saved["openRequest"] as? [String: Any])
        #expect(Set(open.keys).isSubset(of: ["index", "prompt", "firstMessageIndex", "startedAt", "snapshotID", "knownCostUSD",
                                             "hasUnpricedTurn", "replacedReviewCostUSD", "replacedReviewCostUnknown"]))
        #expect((saved["baselineHashes"] as? [String: String])?["ContentView.swift"]
                == FileHashes.compute(["ContentView.swift": "// agent"])["ContentView.swift"])
    }
}

// The user and the agent change the same file during one request. The agent may not know what the user did there, so the
// user's change is still reported, once.

private let settings = RootFile(name: "Settings.json", maxBytes: 1_000, isAgentEditable: true)
private let manifest = RootFile(name: "Packages.yml", maxBytes: 1_000, isAgentEditable: true)
private let addPackage = call("add", "add_package", #"{"url":"https://github.com/o/wordkit"}"#)
private let removePackage = call("remove", "remove_package", #"{"name":"WordKit"}"#)

@MainActor @Suite(.timeLimit(.minutes(1))) struct AgentChatSharedFileEditsTests {
    @Test(arguments: Ending.allCases)
    func aFileTheUserEditedBeforeTheAgentDidIsReported(ending: Ending) async throws {
        let rig = try await Rig.afterOneRequest(files: ["ContentView.swift": "// one, two"])
        let notes = try await rig.notesInTheNextTwoMessages(
            after: ending, turns: [[look], [edit("ContentView.swift", "two", "TWO")]],
            userEdits: [2: { try rig.userWrites("ContentView.swift", "// ONE, two") }])
        #expect(try rig.store.read(file: "ContentView.swift", in: rig.project.id) == "// ONE, TWO")
        #expect(notes == [["ContentView.swift"], []])
    }

    @Test(arguments: Ending.allCases)
    func laterWritesByTheAgentDoNotHideTheUsersEdit(ending: Ending) async throws {
        let rig = try await Rig.afterOneRequest(files: ["ContentView.swift": "// one, two", "Tests/OldTests.swift": "// one, two"])
        let notes = try await rig.notesInTheNextTwoMessages(
            after: ending,
            turns: [[write("ContentView.swift", "// 1, two"), write("Tests/OldTests.swift", "// 1, two")],
                    [edit("ContentView.swift", "two", "2"), edit("Tests/OldTests.swift", "two", "2")],
                    [write("ContentView.swift", "// all, new"), write("Tests/OldTests.swift", "// all, new")],
                    [edit("ContentView.swift", "new", "newer"), edit("Tests/OldTests.swift", "new", "newer")]],
            userEdits: [2: {
                try rig.userWrites("ContentView.swift", "// user, two")
                try rig.userWrites("Tests/OldTests.swift", "// user, two")
            }])
        #expect(notes == [["ContentView.swift, Tests/OldTests.swift"], []])
    }

    @Test(arguments: Ending.allCases)
    func aFileTheUserAddedAndTheAgentThenWroteIsReported(ending: Ending) async throws {
        let rig = try await Rig.afterOneRequest()
        let notes = try await rig.notesInTheNextTwoMessages(
            after: ending, turns: [[look], [write("New.swift"), write("Tests/NewTests.swift")]],
            userEdits: [2: {
                try rig.userWrites("New.swift")
                try rig.userWrites("Tests/NewTests.swift")
            }])
        #expect(notes == [["New.swift, Tests/NewTests.swift"], []])
    }

    @Test(arguments: Ending.allCases)
    func aRootFileTheUserEditedBeforeTheAgentOrAPackageDidIsReported(ending: Ending) async throws {
        let rig = try await Rig.afterOneRequest(rootFiles: [settings, manifest],
                                                files: ["Settings.json": "one, two", "Packages.yml": "packages: []"])
        let notes = try await rig.notesInTheNextTwoMessages(
            after: ending, turns: [[look], [edit("Settings.json", "two", "TWO"), addPackage]],
            packages: RootFilePackages(file: rig.url("Packages.yml")),
            userEdits: [2: {
                try rig.userWrites("Settings.json", "ONE, two")
                try rig.userWrites("Packages.yml", "packages: [] # user")
            }])
        #expect(notes == [["Packages.yml, Settings.json"], []])
    }

    @Test(arguments: Ending.allCases)
    func aFileTheUserEditedAndTheAgentThenDeletedIsTheAgentsDeletion(ending: Ending) async throws {
        let rig = try await Rig.afterOneRequest(files: ["Gone.swift": "// a"])
        let notes = try await rig.notesInTheNextTwoMessages(after: ending, turns: [[look], [delete("Gone.swift")]],
                                                            userEdits: [2: { try rig.userWrites("Gone.swift") }])
        #expect(notes == [[], []])
    }

    @Test(arguments: Ending.allCases)
    func nothingIsReportedWhenOnlyTheAgentWritesEditsDeletesAndMakesAFileAgain(ending: Ending) async throws {
        let names = ["ContentView.swift", "New.swift", "Tests/NewTests.swift", "Settings.json"]
        let rig = try await Rig.afterOneRequest(rootFiles: [settings, manifest],
                                                files: ["Settings.json": "one", "Packages.yml": "packages: []"])
        let notes = try await rig.notesInTheNextTwoMessages(
            after: ending,
            turns: [names.map { write($0, "// one") } + [addPackage], names.map { edit($0, "one", "two") } + [removePackage],
                    names.map(delete), names.map { write($0, "// again") }, names.map { edit($0, "again", "at last") }],
            packages: RootFilePackages(file: rig.url("Packages.yml")))
        #expect(try rig.store.read(file: "New.swift", in: rig.project.id) == "// at last")
        #expect(notes == [[], []])
    }

    @Test func anEditMadeBeforeARetryIsReportedEvenIfTheRetryWritesTheSameFile() async throws {
        let rig = try await Rig.afterOneRequest(files: ["ContentView.swift": "// one, two"])
        let (chat, backend) = rig.chat([.failure(AgentError.http(status: 500, body: "server broke")),
                                        tools([edit("ContentView.swift", "two", "TWO"), build]), done, done])
        #expect(try await chat.send("Second", model: model).outcome == "api_error")
        try rig.userWrites("ContentView.swift", "// ONE, two")
        #expect(try await chat.retryFailed().outcome == "succeeded")
        #expect(try await notes(in: rig.nextMessage(from: chat, backend)) == ["ContentView.swift"])
    }

    @Test func anEditMadeDuringALiveQuestionIsReportedEvenIfTheAgentThenWritesTheSameFile() async throws {
        let rig = try await Rig.afterOneRequest(files: ["ContentView.swift": "// one, two"])
        let (chat, backend) = rig.chat([tools([ask]), tools([edit("ContentView.swift", "two", "TWO"), build]), done, done])
        let request = Task { try await chat.send("Second", model: model) }
        while chat.pendingAsk == nil { await Task.yield() }
        try rig.userWrites("ContentView.swift", "// ONE, two")
        try await chat.answer(answers)
        #expect(try await request.value.outcome == "succeeded")
        #expect(try await notes(in: rig.nextMessage(from: chat, backend)) == ["ContentView.swift"])
    }
}
