import Testing
import Foundation
@testable import AgentKit

private struct FakeBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

private let changeNote = "Files changed by the user since your last turn:"

private func turn(_ content: [ContentBlock], _ stop: StopReason) -> ScriptedBackend.Step {
    .turn(AgentTurn(content: content, stopReason: stop, usage: TokenUsage(), servedModel: "claude-opus-5-5"))
}
private func call(_ id: String, _ name: String, _ json: String) -> ContentBlock {
    .toolUse(id: id, name: name, input: try? JSONValue.parse(json), rawInput: json)
}

/// A chat whose first request has the agent write `written`; every later request is only answered.
@MainActor
private struct Rig {
    let store: ProjectStore
    let project: Project
    let backend: ScriptedBackend
    let chat: AgentChat

    init(written: String = "Tests/AgentTests.swift", policy: ToolPolicy = .default) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TestsChatTests-\(UUID().uuidString)")
        let done = turn([.text("Done.")], .endTurn)
        store = ProjectStore(root: root)
        project = try store.create(name: "T")
        backend = ScriptedBackend([turn([call("w", "write_file", #"{"name":"\#(written)","contents":"// agent"}"#)], .toolUse),
                                   turn([call("b", "build", "{}")], .toolUse), done, done, done])
        chat = Self.makeChat(store, project, backend, policy)
        try write("Tests/UserTests.swift", "// before")
        _ = try await chat.send("Start", model: "claude-opus-5-5")
    }

    static func makeChat(_ store: ProjectStore, _ project: Project, _ backend: ScriptedBackend, _ policy: ToolPolicy = .default) -> AgentChat {
        AgentChat(store: store, projectID: project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true },
                  backend: { _ in backend }, policy: policy)
    }

    func write(_ path: String, _ contents: String) throws { try store.write(path: path, contents: contents, in: project.id) }
    func read(_ path: String) -> String? { try? store.read(path: path, in: project.id) }

    /// The text of the user message the next request sends, from this chat or another on the same project.
    func nextMessage(from other: AgentChat? = nil) async throws -> String {
        _ = try await (other ?? chat).send("Next", model: "claude-opus-5-5")
        let message = try #require(backend.requests.last?.messages.last)
        return message.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }
}

@MainActor @Suite struct TestsFolderChatTests {
    @Test func undoTakesBackTheTestTheAgentWrote() async throws {
        let rig = try await Rig()
        #expect(rig.read("Tests/AgentTests.swift") == "// agent")
        #expect(try rig.chat.undo())
        #expect(try rig.store.testFiles(of: rig.project.id) == ["Tests/UserTests.swift"])
    }

    /// With `Tests/` read-only for the agent, everything that changed there is the user's, and Undo keeps no copy of it.
    @Test func undoLeavesTestsAloneWhenTheAgentMayNotChangeThem() async throws {
        let rig = try await Rig(written: "ContentView.swift", policy: ToolPolicy(readOnlyPathPrefixes: ["Tests/"]))
        try rig.write("Tests/UserTests.swift", "// user")
        try rig.write("Tests/AddedTests.swift", "// user")
        #expect(try rig.chat.undo())
        #expect(rig.read("ContentView.swift") != "// agent")
        #expect(rig.read("Tests/UserTests.swift") == "// user")
        #expect(rig.read("Tests/AddedTests.swift") == "// user")
    }

    @Test func undoLeavesASourceFileAloneWhenTheAgentMayNotChangeIt() async throws {
        let rig = try await Rig(policy: ToolPolicy(readOnlyPathPrefixes: ["ContentView"]))
        try rig.write("ContentView.swift", "// user")
        #expect(try rig.chat.undo())
        #expect(rig.read("ContentView.swift") == "// user")
        #expect(rig.read("Tests/AgentTests.swift") == nil)
    }

    /// Undo says the files are back as they were, so the agent has to hear of the ones that aren't.
    @Test func whatTheUserDidToASourceUndoLeftAloneIsStillReported() async throws {
        let rig = try await Rig(policy: ToolPolicy(readOnlyPathPrefixes: ["ContentView", "App"]))
        try rig.write("ContentView.swift", "// user")
        try rig.write("ContentViewMore.swift", "// user")
        try rig.store.delete(path: "App.swift", in: rig.project.id)
        #expect(try rig.chat.undo())
        #expect(try await rig.nextMessage()
            .contains("\(changeNote) ContentView.swift, ContentViewMore.swift, App.swift (deleted)\n"))
        #expect(try await !rig.nextMessage().contains(changeNote), "said once")
    }

    @Test func whatTheUserDidToTestsUndoLeftAloneIsStillReported() async throws {
        let rig = try await Rig(written: "ContentView.swift", policy: ToolPolicy(readOnlyPathPrefixes: ["Tests/"]))
        try rig.write("Tests/UserTests.swift", "// user")
        #expect(try rig.chat.undo())
        let message = try await rig.nextMessage()
        #expect(message.contains("\(changeNote) Tests/UserTests.swift\n"))
    }

    /// Undo put the old file back itself, and the note about Undo covers that.
    @Test func aProtectedSourceUndoBroughtBackIsNotReported() async throws {
        let rig = try await Rig(policy: ToolPolicy(readOnlyPathPrefixes: ["ContentView"]))
        let before = rig.read("ContentView.swift")
        _ = try rig.store.renameFile(rig.project.id, from: "ContentView.swift", to: "Mine.swift")
        #expect(try rig.chat.undo())
        #expect(rig.read("ContentView.swift") == before)
        #expect(try await !rig.nextMessage().contains(changeNote))
    }

    @Test func aTestTheUserChangedAddedOrDeletedIsReportedAndTheAgentsOwnIsNot() async throws {
        let rig = try await Rig()
        #expect(try await !rig.nextMessage().contains(changeNote))
        try rig.write("Tests/AddedTests.swift", "// user")
        try rig.store.delete(path: "Tests/UserTests.swift", in: rig.project.id)
        let message = try await rig.nextMessage()
        #expect(message.contains("\(changeNote) Tests/AddedTests.swift, Tests/UserTests.swift (deleted)"))
        #expect(!message.contains("- Tests/"))
    }

    @Test func undoingOrRestoringIsNotReportedAsTheUsersEditToTheTests() async throws {
        let rig = try await Rig()
        #expect(try rig.chat.undo())
        #expect(try await !rig.nextMessage().contains(changeNote))
        let saved = try rig.chat.saveCheckpoint(name: "c")
        try rig.write("Tests/UserTests.swift", "// user")
        #expect(try rig.chat.restoreCheckpoint(id: saved.id))
        #expect(rig.read("Tests/UserTests.swift") == "// before")
        #expect(try await !rig.nextMessage().contains(changeNote))
    }

    /// A chat saved before tests were compared can't say who wrote the ones that are there. The sources' hashes hold no
    /// test, so a version that doesn't compare tests never takes one for a deleted source.
    @Test func aChatSavedBeforeTestsWereComparedReportsNone() async throws {
        let rig = try await Rig()
        let url = AgentChat.threadURL(store: rig.store, projectID: rig.project.id)
        var saved = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect((saved["baselineHashes"] as? [String: String])?.keys.contains { $0.hasPrefix("Tests/") } == false)
        #expect(saved.removeValue(forKey: "testBaselineHashes") != nil)
        try JSONSerialization.data(withJSONObject: saved).write(to: url)
        let reopened = Rig.makeChat(rig.store, rig.project, rig.backend)
        #expect(try await !rig.nextMessage(from: reopened).contains(changeNote))
    }
}
