import Testing
import Foundation
@testable import AgentKit

private struct FakeBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

private let plist = RootFile(name: "Info.plist", maxBytes: 64, isAgentEditable: true)
private let icon = RootFile(name: "AppIcon.png", maxBytes: 64, isAgentEditable: false)
private let changeNote = "Files changed by the user since your last turn:"

private func turn(_ content: [ContentBlock], _ stop: StopReason) -> ScriptedBackend.Step {
    .turn(AgentTurn(content: content, stopReason: stop, usage: TokenUsage(), servedModel: "claude-opus-5-5"))
}
private func call(_ id: String, _ name: String, _ json: String) -> ContentBlock {
    .toolUse(id: id, name: name, input: try? JSONValue.parse(json), rawInput: json)
}
private let done = turn([.text("Done.")], .endTurn)

/// A chat whose first request has the agent write `Info.plist`; every later request is only answered.
@MainActor
private struct Rig {
    let store: ProjectStore
    let project: Project
    let backend: ScriptedBackend
    let chat: AgentChat

    init(_ rootFiles: [RootFile] = [plist, icon], policy: ToolPolicy = .default) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RootChatTests-\(UUID().uuidString)")
        let store = ProjectStore(root: root, rootFiles: rootFiles)
        let project = try store.create(name: "T")
        let file = rootFiles.isEmpty ? "ContentView.swift" : "Info.plist"
        let backend = ScriptedBackend([turn([call("w", "write_file", #"{"name":"\#(file)","contents":"agent"}"#)], .toolUse),
                                       turn([call("b", "build", "{}")], .toolUse), done, done, done])
        self.store = store; self.project = project; self.backend = backend
        chat = AgentChat(store: store, projectID: project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true },
                         backend: { _ in backend }, policy: policy)
        _ = try await chat.send("Start", model: "claude-opus-5-5")
    }

    func url(_ name: String) -> URL { store.directory(project.id).appendingPathComponent(name) }
    func put(_ name: String, _ data: Data) throws { try data.write(to: url(name)) }

    /// The text of the user message the next request sends.
    func nextMessage() async throws -> String {
        _ = try await chat.send("Next", model: "claude-opus-5-5")
        let message = try #require(backend.requests.last?.messages.last)
        return message.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }
}

@MainActor @Suite struct RootFileChatTests {
    @Test func theAgentsOwnWriteIsNotReportedAsTheUsers() async throws {
        let rig = try await Rig()
        #expect(try await !rig.nextMessage().contains(changeNote))
    }

    @Test func aRootFileTheUserEditedIsReported() async throws {
        let rig = try await Rig()
        try rig.put("Info.plist", Data("agent and user".utf8))
        let message = try await rig.nextMessage()
        #expect(message.contains("\(changeNote) Info.plist"))
        // It is named as changed, not listed with the sources.
        #expect(message.contains("The project currently contains these files:\n- App.swift\n- ContentView.swift"))
        #expect(!message.contains("- Info.plist"))
    }

    @Test func aRootFileTheUserDeletedIsReportedAndSoIsOneTheyAddedBack() async throws {
        let rig = try await Rig()
        try FileManager.default.removeItem(at: rig.url("Info.plist"))
        #expect(try await rig.nextMessage().contains("\(changeNote) Info.plist (deleted)"))
        try rig.put("Info.plist", Data("back".utf8))
        let message = try await rig.nextMessage()
        #expect(message.contains("\(changeNote) Info.plist") && !message.contains("(deleted)"))
    }

    @Test func afterUndoOnlyARootFileItLeftAloneIsReported() async throws {
        let rig = try await Rig()
        #expect(try rig.chat.undo())
        #expect(try await !rig.nextMessage().contains(changeNote))

        let readOnly = try await Rig(policy: ToolPolicy(readOnlyPathPrefixes: ["Info"]))
        try readOnly.put("Info.plist", Data("user".utf8))
        #expect(try readOnly.chat.undo())
        #expect(try await readOnly.nextMessage().contains("\(changeNote) Info.plist\n"))
    }

    @Test func aChangedSourceComesBeforeAChangedRootFile() async throws {
        let rig = try await Rig()
        try rig.put("Info.plist", Data("user".utf8))
        try rig.store.write(file: "ContentView.swift", contents: "// user", in: rig.project.id)
        #expect(try await rig.nextMessage().contains("\(changeNote) ContentView.swift, Info.plist"))
    }

    @Test(arguments: ["oversized", "not UTF-8", "a link", "a folder"])
    func aRootFileThatCannotBeReadAsTextIsLeftOutWithoutFailingTheRequest(state: String) async throws {
        let rig = try await Rig()
        try FileManager.default.removeItem(at: rig.url("Info.plist"))
        switch state {
        case "oversized": try rig.put("Info.plist", Data(repeating: 65, count: 65))
        case "not UTF-8": try rig.put("Info.plist", Data([0xFF, 0xFE, 0x00]))
        case "a link":
            let outside = rig.store.root.appendingPathComponent("outside")
            try Data("secret".utf8).write(to: outside)
            try FileManager.default.createSymbolicLink(at: rig.url("Info.plist"), withDestinationURL: outside)
        default: try FileManager.default.createDirectory(at: rig.url("Info.plist"), withIntermediateDirectories: false)
        }
        #expect(try await !rig.nextMessage().contains(changeNote))
    }

    @Test func aFileTheAgentMayNotEditIsNotTracked() async throws {
        let rig = try await Rig()
        try rig.put("AppIcon.png", Data("x".utf8))
        #expect(try await !rig.nextMessage().contains(changeNote))
    }

    @Test func withoutRootFilesTheSameFileOnDiskIsNotMentioned() async throws {
        let rig = try await Rig([])
        try rig.put("Info.plist", Data("user".utf8))
        #expect(try await !rig.nextMessage().contains("Info.plist"))
    }
}
