import AgentKit
import Foundation
import Testing
@testable import AgentKitUI

// What the transcript shows as the user's turns, against a real AgentChat. The thread's user messages carry context the
// user never typed (file list, changed-files note, notes, continue/undo/restore notes), so a turn is derived from a
// request, never from a message.

private final class FakeBuilder: AgentBuilding, @unchecked Sendable {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

private let opus = "claude-opus-5-5"
private func turn(_ stop: StopReason, _ content: [ContentBlock]) -> ScriptedBackend.Step {
    .turn(AgentTurn(content: content, stopReason: stop, usage: TokenUsage(), servedModel: opus))
}
private let done = turn(.endTurn, [.text("Done.")])
private let apiFailure: ScriptedBackend.Step = .failure(AgentError.http(status: 500, body: "server broke"))
private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 9])

@MainActor
private struct Rig {
    let store: ProjectStore
    let project: Project
    let chat: AgentChat
    let backend: ScriptedBackend

    init(_ steps: [ScriptedBackend.Step]) throws {
        store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("UserTurn-\(UUID().uuidString)"))
        project = try store.create(name: "T")
        let backend = ScriptedBackend(steps)
        self.backend = backend
        chat = AgentChat(store: store, projectID: project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true },
                         backend: { _ in backend }, clock: { Date(timeIntervalSince1970: 5_000) })
    }

    var threadURL: URL { AgentChat.threadURL(store: store, projectID: project.id) }
    var thread: AgentThread? { chat.thread }
    var turns: [AgentChatUserTurn] { AgentChatUserTurn.turns(in: chat.thread, active: nil, interrupted: chat.interrupted) }

    func attach(_ name: String) throws -> AttachmentRef {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("turn-src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let url = scratch.appendingPathComponent(name)
        try png.write(to: url)
        let staged = StagedAttachment(url: url, originalName: name, kind: AssetKind(fileName: name)!, bytes: png.count)
        return try store.attachmentStore(for: project.id).commit([staged])[0]
    }

    func texts(of message: AgentMessage) -> String {
        message.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }
}

@MainActor @Suite struct UserTurnTests {
    // (a) Prompt only

    @Test func aTurnShowsOnlyWhatWasTypedEvenThoughTheModelGotTheComposedMessage() async throws {
        let rig = try Rig([done, done])
        try await rig.chat.send("first", model: opus)
        // An edit made outside the agent, so the next message carries a changed-files note too.
        try rig.store.write(file: "ContentView.swift", contents: "// edited by hand", in: rig.project.id)
        let shot = try rig.attach("shot.png")
        try await rig.chat.send("make it blue", attachments: [shot], model: opus)

        let thread = try #require(rig.thread)
        let sent = rig.texts(of: thread.messages[try #require(thread.requests.last?.firstMessageIndex)])
        #expect(sent.contains("The project currently contains these files"))  // the model did get the context…
        #expect(sent.contains("Attached (in order)"))

        let turns = rig.turns
        #expect(turns.map(\.prompt) == ["first", "make it blue"])  // …and the user sees none of it
        #expect(turns[1].attachments == [shot])
        #expect(turns.allSatisfy { !$0.prompt.contains("The project currently contains") })
    }

    // (b) Exact per-request matching

    @Test func twoRequestsSharingOneUserMessageEachShowTheirOwnPrompt() async throws {
        // The first request fails before any reply, so the user message is still the tail and the next send joins it.
        let rig = try Rig([apiFailure, done])
        try await rig.chat.send("first try", model: opus)
        try await rig.chat.send("second try", model: opus)

        let requests = try #require(rig.thread?.requests)
        #expect(requests.count == 2)
        #expect(requests[0].firstMessageIndex == requests[1].firstMessageIndex)  // the shared message
        #expect(rig.turns.map(\.prompt) == ["first try", "second try"])
        #expect(rig.turns.map(\.messageIndex) == requests.map(\.firstMessageIndex))
    }

    @Test func aKilledRequestWithoutAReplyIsReplacedByTheNewMessage() async throws {
        let rig = try Rig([done])
        // A thread a kill left behind: the user message and its open request, no summary.
        var killed = AgentThread.new(model: opus, provider: .anthropic)
        killed = killed.appendingUserContent([.text("killed prompt\n\nThe project currently contains these files:\n- ContentView.swift")])
        killed.openRequest = AgentOpenRequest(index: 0, prompt: "killed prompt", firstMessageIndex: 0,
                                              startedAt: Date(timeIntervalSince1970: 4_000))
        try AgentChat.write(killed, to: rig.threadURL)
        try rig.chat.load()

        #expect(rig.turns.map(\.prompt) == ["killed prompt"])
        #expect(rig.turns.first?.id == .interrupted)

        try await rig.chat.send("typed instead", model: opus)
        #expect(rig.chat.interrupted == nil)
        // Giving it up takes it back out: the new message replaces it rather than repeating it.
        #expect(rig.turns.map(\.prompt) == ["typed instead"])
    }

    @Test func aKilledRequestThatGotFurtherStaysAsItsOwnTurn() async throws {
        let rig = try Rig([done])
        var killed = AgentThread.new(model: opus, provider: .anthropic)
        killed = killed.appendingUserContent([.text("original ask\n\nThe project currently contains these files:\n- ContentView.swift")])
        killed.messages.append(AgentMessage(role: .assistant, content: [.text("working on it")]))
        killed.openRequest = AgentOpenRequest(index: 0, prompt: "original ask", firstMessageIndex: 0,
                                              startedAt: Date(timeIntervalSince1970: 4_000))
        try AgentChat.write(killed, to: rig.threadURL)
        try rig.chat.load()

        try await rig.chat.send("typed instead", model: opus)
        let requests = try #require(rig.thread?.requests)
        #expect(requests.first?.outcome == "interrupted" && requests.count == 2)
        #expect(rig.turns.map(\.prompt) == ["original ask", "typed instead"])
        #expect(rig.turns.map(\.messageIndex) == requests.map(\.firstMessageIndex))
    }

    @Test func theRequestInFlightIsTheLastTurnAndNeverDoubledOnceItsSummaryLands() async throws {
        let rig = try Rig([done])
        let live = AgentChatPendingRequest(index: 0, prompt: "running now", attachments: [])
        #expect(AgentChatUserTurn.turns(in: nil, active: live, interrupted: nil).map(\.id) == [.active])
        try await rig.chat.send("running now", model: opus)
        // The pending record can outlive the summary for a moment; the summary wins.
        let turns = AgentChatUserTurn.turns(in: rig.thread, active: live, interrupted: nil)
        #expect(turns.map(\.id) == [.request(position: 0)])
    }

    // (c) Context-only messages are hidden

    @Test func theContinueNoteAndTheChangedFilesNoteNeverBecomeATurn() async throws {
        let rig = try Rig([done])
        var killed = AgentThread.new(model: opus, provider: .anthropic)
        killed = killed.appendingUserContent([.text("original ask")])
        killed.messages.append(AgentMessage(role: .assistant, content: [.text("working on it")]))
        killed.openRequest = AgentOpenRequest(index: 0, prompt: "original ask", firstMessageIndex: 0,
                                              startedAt: Date(timeIntervalSince1970: 4_000))
        try AgentChat.write(killed, to: rig.threadURL)
        try rig.chat.load()
        try rig.store.write(file: "ContentView.swift", contents: "// changed while closed", in: rig.project.id)
        _ = try await rig.chat.continueInterrupted()

        let thread = try #require(rig.thread)
        let noteIndex = try #require(thread.messages.indices.last { index in
            thread.messages[index].role == .user && rig.texts(of: thread.messages[index]).contains("Continue from where you left off")
        })
        #expect(rig.turns.map(\.prompt) == ["original ask"])
        #expect(!rig.turns.map(\.messageIndex).contains(noteIndex))
    }

    @Test func undoAndRestoreNotesNeverBecomeATurn() async throws {
        let rig = try Rig([done, done])
        try await rig.chat.send("one", model: opus)
        let checkpoint = try rig.chat.saveCheckpoint(name: "mark")
        try await rig.chat.send("two", model: opus)
        #expect(try rig.chat.undo())
        #expect(try rig.chat.restoreCheckpoint(id: checkpoint.id))

        let thread = try #require(rig.thread)
        let contextOnly = thread.messages.indices.filter { index in
            let text = rig.texts(of: thread.messages[index])
            return thread.messages[index].role == .user && !thread.requests.contains { $0.firstMessageIndex == index }
                && (text.contains(AgentChat.undoNote) || text.contains("restored"))
        }
        #expect(!contextOnly.isEmpty)  // the notes exist in the thread…
        #expect(rig.turns.map(\.prompt).count == thread.requests.count)  // …and none of them is a turn
        #expect(Set(rig.turns.map(\.messageIndex)).isDisjoint(with: contextOnly))
    }

    // (d) Link stability

    @Test func aRequestsMessageIndexKeepsPointingAtItsMessageAfterLaterRequests() async throws {
        let rig = try Rig([done, done, done])
        try await rig.chat.send("alpha", model: opus)
        let firstText = rig.texts(of: try #require(rig.thread?.messages[0]))
        try await rig.chat.send("beta", model: opus)
        _ = try rig.chat.saveCheckpoint(name: "c")
        try await rig.chat.send("gamma", model: opus)

        let thread = try #require(rig.thread)
        #expect(rig.texts(of: thread.messages[thread.requests[0].firstMessageIndex]) == firstText)
        for request in thread.requests {
            let message = thread.messages[request.firstMessageIndex]
            #expect(message.role == .user)
            #expect(rig.texts(of: message).contains(request.prompt))
        }
    }
}
