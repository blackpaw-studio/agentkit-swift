import AgentKit
import Foundation
import Testing
@testable import AgentKitUI

// State transitions of the chat view model, against a real AgentChat and a scripted backend. Expectations come from
// the scenario scripts the chat UI was first built with (steer, retry, history, review, answer).

private final class FakeBuilder: AgentBuilding, @unchecked Sendable {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

private let opus = "claude-opus-5-5"
private func call(_ id: String, _ name: String, _ json: String) -> ContentBlock {
    .toolUse(id: id, name: name, input: try? JSONValue.parse(json), rawInput: json)
}
private func tools(_ blocks: ContentBlock...) -> ScriptedBackend.Step {
    .turn(AgentTurn(content: blocks, stopReason: .toolUse, usage: TokenUsage(input: 10, output: 2), servedModel: opus))
}
private func say(_ text: String) -> ScriptedBackend.Step {
    .turn(AgentTurn(content: [.text(text)], stopReason: .endTurn, usage: TokenUsage(input: 10, output: 2), servedModel: opus))
}
private let done = say("Done.")
private let apiFailure: ScriptedBackend.Step = .failure(AgentError.http(status: 500, body: "server broke"))
private let write = call("w", "write_file", #"{"name":"ContentView.swift","contents":"// v"}"#)
private let build = call("b", "build", "{}")
private let editAndFinish: [ScriptedBackend.Step] = [tools(write), tools(build), done]
private let ask = call("a", "ask_user",
                       #"{"questions":[{"id":"q1","question":"Theme?","options":["Light","Dark"],"allow_text":false}]}"#)
private let network = call("n", "request_network_access", #"{"domain":"komga.local:25600","reason":"Read your comics."}"#)
private let finding = #"{"severity":"high","file":"ContentView.swift","line":1,"problem":"It is wrong.","fix":"Make it right."}"#
private let report = tools(call("rep", "report_findings", #"{"findings":[\#(finding)]}"#))

/// A host whose keys, model and lifecycle the test controls.
@MainActor
private final class TestHost: AgentChatHost {
    var defaultModel: AgentModel? = ModelMetadataTable.resolve(provider: .anthropic, id: opus)
    var hasKey = true
    private(set) var keyRequests: [ModelProvider] = []
    private(set) var started = 0
    private(set) var finished: [AgentRequestSummary?] = []
    private(set) var progressReports = 0
    private(set) var fileChanges = 0
    var onStart: (() -> Void)?
    /// Held inside `requestWillStart` until the test lets it go.
    var isStartHeld = false

    func hasKey(for ref: ModelRef) -> Bool { hasKey }
    func requestAPIKey(for provider: ModelProvider) { keyRequests.append(provider) }
    func requestWillStart() async {
        started += 1
        onStart?()
        while isStartHeld { await Task.yield() }
    }
    func requestProgressDidChange(runner: AgentRunner, newEntries: [AgentLogEntry]) { progressReports += 1 }
    func requestDidFinish(_ summary: AgentRequestSummary?) async { finished.append(summary) }
    func projectFilesChanged() { fileChanges += 1 }
}

/// A host that keeps its model alive, the way an app's chat session does.
@MainActor
private final class OwningHost: AgentChatHost {
    var model: AgentChatViewModel?
    var defaultModel: AgentModel? = ModelMetadataTable.resolve(provider: .anthropic, id: opus)
    func hasKey(for ref: ModelRef) -> Bool { true }
}

private final class ModelBox: @unchecked Sendable {
    @MainActor weak var model: AgentChatViewModel?
}

@MainActor
private struct Rig {
    let store: ProjectStore
    let project: Project
    let backend: ScriptedBackend
    let host = TestHost()
    let model: AgentChatViewModel

    init(_ steps: [ScriptedBackend.Step], gate: (any AgentForegroundGate)? = nil, runApp: AgentRunHandler? = nil,
         store existing: (ProjectStore, Project)? = nil) throws {
        if let existing { (store, project) = existing } else {
            store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("VM-\(UUID().uuidString)"))
            project = try store.create(name: "T")
        }
        let backend = ScriptedBackend(steps)
        self.backend = backend
        let box = ModelBox()
        let chat = AgentChat(store: store, projectID: project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend }, clock: { Date(timeIntervalSince1970: 5_000) },
                             onDelta: { delta in box.model?.receive(delta) }, runApp: runApp, foregroundGate: gate)
        model = AgentChatViewModel(chat: chat, host: host, store: store, projectID: project.id,
                                   composer: AttachmentComposer(stagingRoot: FileManager.default.temporaryDirectory
                                       .appendingPathComponent("vm-staging-\(UUID().uuidString)")))
        box.model = model
    }

    var summaries: [AgentRequestSummary] { model.chat.thread?.requests ?? [] }

    func type(_ text: String) { model.draftText = text }

    func attach(_ name: String) throws -> StagedAttachment {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vm-src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 9])
        try png.write(to: url)
        return StagedAttachment(url: url, originalName: name, kind: AssetKind(fileName: name)!, bytes: png.count)
    }
}

private extension AgentChatViewModel {
    /// The request's runner has started working, so steering text is accepted.
    var isUnderway: Bool {
        guard let runner = activeRunner else { return false }
        if case .idle = runner.phase { return false }
        return true
    }
}

/// Lets the main actor run other work until `condition` holds, with no wall-clock waiting.
@MainActor
private func settle(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<20_000 {
        if condition() { return }
        await Task.yield()
    }
    throw SettleTimeout()
}
private struct SettleTimeout: Error {}

@MainActor @Suite struct ViewModelTests {
    // MARK: Send

    @Test func sendClearsTheDraftAndTheChipsOnceItIsAccepted() async throws {
        let rig = try Rig([done])
        rig.type("  make it blue  ")
        let staged = try rig.attach("shot.png")
        rig.model.composer.add(staged: [("shot.png", .success(staged))])

        #expect(rig.model.send())
        #expect(rig.model.draftText.isEmpty && rig.model.composer.isEmpty)
        #expect(rig.model.pending?.prompt == "make it blue" && rig.model.isRunning)
        await rig.model.waitForRequest()

        #expect(rig.summaries.map(\.prompt) == ["make it blue"])
        #expect(rig.summaries.first?.attachments?.map(\.name) == ["shot.png"])
        #expect(!rig.model.isRunning && rig.model.pending == nil)
        #expect(rig.host.started == 1 && rig.host.finished.count == 1)
    }

    @Test func theRequestWaitsForTheHostToFinishStarting() async throws {
        let rig = try Rig([done])
        rig.host.isStartHeld = true
        rig.type("make it blue")
        #expect(rig.model.send())
        try await settle { rig.host.started == 1 }
        for _ in 0..<50 { await Task.yield() }
        #expect(rig.backend.requests.isEmpty && rig.model.isRunning)

        rig.host.isStartHeld = false
        await rig.model.waitForRequest()
        #expect(rig.summaries.count == 1)
    }

    @Test func aRefusedSendKeepsTheTextAndTheChipsAndSaysWhy() async throws {
        let rig = try Rig([done])
        rig.type("make it blue")
        let staged = try rig.attach("shot.png")
        rig.model.composer.add(staged: [("shot.png", .success(staged))])
        // The staged copy is gone before the send moves it into the project.
        try FileManager.default.removeItem(at: staged.url)

        #expect(!rig.model.send())
        #expect(rig.model.draftText == "make it blue" && !rig.model.composer.isEmpty)
        #expect(rig.model.lastError != nil && !rig.model.isRunning)
        #expect(rig.backend.requests.isEmpty)
    }

    @Test func noKeyForTheNextModelSetsNeedsKeyAndAsksTheHostAndKeepsTheDraft() async throws {
        let rig = try Rig([done])
        rig.host.hasKey = false
        rig.type("hello")

        #expect(!rig.model.send())
        #expect(rig.model.needsKey && rig.host.keyRequests == [.anthropic])
        #expect(rig.model.draftText == "hello" && rig.backend.requests.isEmpty)
        #expect(rig.model.offersAddingKey)

        rig.host.hasKey = true
        rig.model.needsKey = false
        #expect(rig.model.send())
        await rig.model.waitForRequest()
        #expect(rig.summaries.count == 1)
    }

    @Test func aChatWithNoModelSaysSoInsteadOfSending() async throws {
        let rig = try Rig([done])
        rig.host.defaultModel = nil
        rig.type("hello")
        #expect(!rig.model.send())
        #expect(rig.model.lastError == "No model is set for this chat." && rig.model.draftText == "hello")
    }

    @Test func pendingShowsWhileTheRequestRunsAndCancelEndsIt() async throws {
        let rig = try Rig([.hang])
        rig.type("slow one")
        #expect(rig.model.send())
        try await settle { rig.model.isUnderway }
        #expect(rig.model.pending == AgentChatPendingRequest(index: 0, prompt: "slow one"))
        #expect(rig.model.userTurns.map(\.id) == [.active])

        rig.model.cancel()
        await rig.model.waitForRequest()
        #expect(rig.model.pending == nil && !rig.model.isRunning)
        #expect(rig.summaries.first?.outcome == "cancelled")
    }

    @Test func aBackgroundExpiryStopsTheRequestLikeCancelAndSaysSoInItsLog() async throws {
        let rig = try Rig([.hang])
        rig.type("slow one")
        #expect(rig.model.send())
        try await settle { rig.model.isUnderway }

        rig.model.cancelRequest(reason: .backgroundExpired)
        await rig.model.waitForRequest()
        #expect(!rig.model.isRunning)
        #expect(rig.summaries.first?.outcome == "cancelled")
        #expect(rig.summaries.first?.log.contains { $0.kind == .stoppedInBackground } == true)
    }

    // MARK: Retry, continue, answer, resume

    @Test func retryResumesAFailedRequestFromWhereItStopped() async throws {
        let rig = try Rig([apiFailure, done])
        rig.type("first try")
        rig.model.send()
        await rig.model.waitForRequest()
        let failed = try #require(rig.model.retryableRequest)
        #expect(failed.prompt == "first try")

        rig.model.retry()
        #expect(rig.model.pending?.prompt == "first try")
        await rig.model.waitForRequest()
        #expect(rig.summaries.count == 1 && rig.summaries.first?.outcome == "answered")
        #expect(rig.model.retryableRequest == nil)
    }

    @Test func continueInterruptedRunsTheSavedRequestWithoutRetypingIt() async throws {
        let rig = try Rig([done])
        var killed = AgentThread.new(model: opus, provider: .anthropic)
        killed = killed.appendingUserContent([.text("original ask")])
        killed.messages.append(AgentMessage(role: .assistant, content: [.text("working on it")]))
        killed.openRequest = AgentOpenRequest(index: 0, prompt: "original ask", firstMessageIndex: 0,
                                              startedAt: Date(timeIntervalSince1970: 4_000))
        try AgentChat.write(killed, to: AgentChat.threadURL(store: rig.store, projectID: rig.project.id))
        rig.model.load()
        #expect(rig.model.interrupted?.prompt == "original ask")

        rig.model.continueInterrupted()
        #expect(rig.model.pending?.prompt == "original ask")
        await rig.model.waitForRequest()
        #expect(rig.summaries.map(\.prompt) == ["original ask"] && rig.model.interrupted == nil)
    }

    @Test func answeringResumesTheRequestThatWasWaiting() async throws {
        let rig = try Rig([tools(ask), done])
        rig.type("add a theme")
        rig.model.send()
        try await settle { rig.model.pendingAsk != nil }
        try await settle { !rig.model.answerDraft.questions.isEmpty }
        #expect(rig.model.answerDraft.questions.map(\.id) == ["q1"])

        rig.model.answer([AgentAnswer(questionID: "q1", choice: "Dark")])
        await rig.model.waitForRequest()
        #expect(rig.model.pendingAsk == nil && rig.summaries.count == 1)
    }

    @Test func resumePausedContinuesARequestThatWaitedToRunTheApp() async throws {
        let gate = HandGate()
        let handler: AgentRunHandler = { _ in AgentAppRunReport(outcome: .running, ranForMs: 5000, logTail: "ready", leftOpen: true) }
        let first = try Rig([tools(write), tools(build), done], gate: gate, runApp: handler)
        gate.open()
        first.type("first")
        first.model.send()
        await first.model.waitForRequest()
        gate.close()

        // The second request pauses on the closed gate when it runs the app, and the app is killed there.
        let paused = try Rig([tools(write, build, call("r", "run", "{}")), done], gate: gate, runApp: handler,
                             store: (first.store, first.project))
        paused.type("make it better")
        paused.model.send()
        try await settle { paused.model.chat.pausedFor != nil }
        let saved = try Data(contentsOf: AgentChat.threadURL(store: first.store, projectID: first.project.id))
        paused.model.cancel()
        await paused.model.waitForRequest()
        try saved.write(to: AgentChat.threadURL(store: first.store, projectID: first.project.id))

        let reopened = try Rig([done], gate: gate, runApp: handler, store: (first.store, first.project))
        reopened.model.load()
        #expect(reopened.model.pendingPause != nil && reopened.model.isAwaitingUser)
        gate.open()
        reopened.model.resumePaused()
        #expect(reopened.model.pending?.prompt == "make it better")
        await reopened.model.waitForRequest()
        #expect(reopened.model.pendingPause == nil && reopened.summaries.count == 2)
    }

    // MARK: Steering

    @Test func aSteeredMessageCanBeWithdrawnAndOneThatStaysIsDeliveredAtTheNextStep() async throws {
        let rig = try Rig([tools(write), tools(build), done])
        // Steering happens while the first turn is under way; the host's start hook is the earliest moment.
        rig.type("do it")
        rig.model.send()
        try await settle { rig.model.isUnderway }
        let model = rig.model

        #expect(model.steer("not that"))
        let withdrawn = try #require(model.queuedSteer.first)
        model.withdrawSteer(withdrawn.id)
        #expect(model.queuedSteer.isEmpty)
        #expect(model.steer("also add a title"))
        #expect(model.queuedSteer.map(\.text) == ["also add a title"])
        await model.waitForRequest()

        let delivered = rig.backend.requests.dropFirst().flatMap(\.messages).flatMap(\.content).compactMap { block -> String? in
            if case .text(let text) = block { text } else if case .toolResult(_, let text, _, _, _) = block { text } else { nil }
        }
        #expect(delivered.contains { $0.contains("also add a title") })
        #expect(!delivered.contains { $0.contains("not that") })
        #expect(model.queuedSteer.isEmpty)
    }

    @Test func steeringTextANeverDeliveredRequestEndsWithComesBackToTheComposer() async throws {
        let rig = try Rig([.hang])
        rig.type("go")
        rig.model.send()
        try await settle { rig.model.isUnderway }
        #expect(rig.model.steer("one more thing"))

        rig.model.cancel()
        await rig.model.waitForRequest()
        #expect(rig.model.takeReturnedDraft() == "one more thing")
        #expect(rig.model.takeReturnedDraft() == nil)
    }

    @Test func typingWhileARequestRunsAddsToItInsteadOfSendingANewOne() async throws {
        let rig = try Rig([.hang])
        rig.type("go")
        rig.model.send()
        try await settle { rig.model.isUnderway }
        rig.type("and make it blue")
        #expect(rig.model.send())
        #expect(rig.model.draftText.isEmpty && rig.model.queuedSteer.map(\.text) == ["and make it blue"])
        rig.model.cancel()
        await rig.model.waitForRequest()
    }

    // MARK: Review

    @Test func aReviewStartsLocksTheChatAndLandsItsResult() async throws {
        let rig = try Rig(editAndFinish + [report])
        rig.type("change it")
        rig.model.send()
        await rig.model.waitForRequest()
        let request = try #require(rig.summaries.first)
        #expect(rig.model.reviewState(of: request) != .hidden)

        rig.model.review(requestIndex: 0)
        #expect(rig.model.reviewingIndex == 0 && rig.model.isBusy && !rig.model.send())
        await rig.model.waitForRequest()
        #expect(rig.model.reviewingIndex == nil && rig.model.reviewErrors.isEmpty)
        #expect(rig.summaries.first?.review?.findings.count == 1)
    }

    @Test func aReviewThatFailsRecordsWhyAndClearsItWhenTriedAgain() async throws {
        let rig = try Rig(editAndFinish + [apiFailure, report])
        rig.type("change it")
        rig.model.send()
        await rig.model.waitForRequest()

        rig.model.review(requestIndex: 0)
        await rig.model.waitForRequest()
        #expect(rig.model.reviewErrors[0] != nil && rig.model.reviewingIndex == nil)

        rig.model.review(requestIndex: 0)
        #expect(rig.model.reviewErrors[0] == nil)
        await rig.model.waitForRequest()
        #expect(rig.summaries.first?.review != nil)
    }

    // MARK: Chats

    @Test func newChatKeepsTheCurrentOneInTheListAndReopenBringsItBack() async throws {
        let rig = try Rig([done, done])
        rig.type("first chat")
        rig.model.send()
        await rig.model.waitForRequest()
        let firstID = try #require(rig.model.chat.chatID)

        rig.model.newChat()
        #expect(rig.model.chat.thread?.requests.isEmpty != false && rig.model.draftText.isEmpty)
        #expect(rig.model.chats.map(\.isCurrent).filter { !$0 }.count == 1)
        let archived = try #require(rig.model.chats.first { !$0.isCurrent })
        #expect(archived.id == firstID)

        rig.model.reopen(archived.id)
        #expect(rig.model.chat.chatID == firstID && rig.summaries.map(\.prompt) == ["first chat"])
        #expect(rig.model.chats.count == 1)  // the empty chat it replaced isn't kept
    }

    @Test func renameAndDeleteChangeTheListAndOnlyArchivedChatsCanBeDeleted() async throws {
        let rig = try Rig([done])
        rig.type("first chat")
        rig.model.send()
        await rig.model.waitForRequest()
        let current = try #require(rig.model.chats.first)

        rig.model.renameChat(current.id, "My chat")
        #expect(rig.model.chats.first?.meta.title == "My chat")
        rig.model.deleteChat(current.id)  // the current chat can't be deleted from the list
        #expect(rig.model.chats.count == 1)

        rig.model.newChat()
        let archived = try #require(rig.model.chats.first { !$0.isCurrent })
        rig.model.deleteChat(archived.id)
        #expect(rig.model.chats.allSatisfy { $0.isCurrent })
    }

    @Test func switchingChatsIsRefusedWhileARequestRuns() async throws {
        let rig = try Rig([.hang])
        rig.type("go")
        rig.model.send()
        try await settle { rig.model.isUnderway }
        #expect(!rig.model.canSwitchChats && !rig.model.canStartNewChat)
        rig.model.newChat()
        #expect(rig.model.isRunning)
        rig.model.cancel()
        await rig.model.waitForRequest()
    }

    // MARK: Model

    @Test func theModelCanBePickedOnlyBeforeTheFirstRequest() async throws {
        let rig = try Rig([done])
        let haiku = ModelRef(provider: .anthropic, id: "claude-haiku-5-5")
        #expect(rig.model.canPickModel)
        rig.model.pickModel(haiku)
        #expect(rig.model.headerModel?.id == haiku.id)

        rig.type("go")
        rig.model.send()
        #expect(!rig.model.canPickModel)  // locked from the moment the request is accepted
        await rig.model.waitForRequest()
        rig.model.pickModel(ModelRef(provider: .anthropic, id: opus))
        #expect(rig.model.headerModel?.id == haiku.id)
    }

    // MARK: Network approval

    @Test func withNetworkApprovalOffARequestForAccessIsDeniedAndNoCardIsExposed() async throws {
        let rig = try Rig([tools(network), tools(build), done])
        rig.model.features = [.chatList, .modelPicker]
        rig.type("comics")
        rig.model.send()
        await rig.model.waitForRequest()

        #expect(rig.model.pendingAsk == nil)
        let allowed = try rig.store.load(rig.project.id).allowedDomains
        #expect(allowed.isEmpty)
        let reply = rig.backend.requests.dropFirst().first?.messages.last?.content.compactMap { block -> String? in
            if case .toolResult(_, let text, _, _, _) = block { text } else { nil }
        }
        #expect(reply?.first?.hasPrefix("denied") == true)
    }

    @Test func withNetworkApprovalOnTheCardIsExposedUntilTheUserAnswers() async throws {
        let rig = try Rig([tools(network), tools(build), done])
        rig.type("comics")
        rig.model.send()
        try await settle { rig.model.pendingAsk != nil }
        #expect(rig.model.pendingAsk?.approval?.domain == "komga.local:25600")
        rig.model.answer([AgentAnswer(questionID: RequestNetworkAccess.questionID, choice: RequestNetworkAccess.deny)])
        await rig.model.waitForRequest()
        #expect(rig.model.pendingAsk == nil)
    }

    @Test func aNetworkApprovalTheHostHidesIsDeniedWhenAThreadReloadedWithItPending() async throws {
        let first = try Rig([tools(network), done])
        first.type("comics")
        first.model.send()
        try await settle { first.model.chat.pendingAsk?.approval != nil }
        let url = AgentChat.threadURL(store: first.store, projectID: first.project.id)
        let saved = try Data(contentsOf: url)
        first.model.cancel()
        await first.model.waitForRequest()
        try saved.write(to: url)

        let reopened = try Rig([done], store: (first.store, first.project))
        reopened.model.features = [.chatList, .modelPicker]
        reopened.model.load()
        #expect(reopened.model.pending != nil)  // the denial resumed the request
        await reopened.model.waitForRequest()
        #expect(reopened.model.chat.pendingAsk == nil && reopened.summaries.count == 1)
        #expect(try reopened.store.load(reopened.project.id).allowedDomains.isEmpty)
    }

    @Test func hidingNetworkApprovalWhileOneIsPendingDeniesItWithoutTheViewInvolved() async throws {
        let rig = try Rig([tools(network), tools(build), done])
        rig.type("comics")
        rig.model.send()
        try await settle { rig.model.chat.pendingAsk?.approval != nil }
        try await settle { !rig.model.answerDraft.questions.isEmpty }  // the view model has seen the card, with it on
        defer { rig.model.cancel() }

        rig.model.features = [.chatList, .modelPicker]
        try await settle { rig.model.chat.pendingAsk == nil }
        await rig.model.waitForRequest()
        #expect(try rig.store.load(rig.project.id).allowedDomains.isEmpty)
    }

    // MARK: Answering in the window before the run exists

    @Test func answeringAgainWhileTheHostIsStillStartingTheRequestDoesNotRunItTwice() async throws {
        let first = try Rig([tools(network), done])
        first.type("comics")
        first.model.send()
        try await settle { first.model.chat.pendingAsk?.approval != nil }
        let url = AgentChat.threadURL(store: first.store, projectID: first.project.id)
        let saved = try Data(contentsOf: url)
        first.model.cancel()
        await first.model.waitForRequest()
        try saved.write(to: url)

        let rig = try Rig([done], store: (first.store, first.project))
        rig.model.load()
        #expect(rig.model.chat.pendingAsk?.approval != nil)
        rig.host.isStartHeld = true
        let deny = [AgentAnswer(questionID: RequestNetworkAccess.questionID, choice: RequestNetworkAccess.deny)]
        rig.model.answer(deny)
        try await settle { rig.host.started == 1 }
        #expect(!rig.model.isAnswerReady)  // Continue is off until the run exists
        rig.model.answer(deny)  // a second tap
        rig.model.features = [.chatList, .modelPicker]  // hiding the card denies it, which is another answer
        for _ in 0..<100 { await Task.yield() }
        #expect(rig.model.isRunning && rig.host.finished.isEmpty)

        rig.host.isStartHeld = false
        await rig.model.waitForRequest()
        #expect(rig.host.started == 1 && rig.host.finished.count == 1)
        #expect(rig.host.finished.first??.outcome == "answered")
        #expect(rig.summaries.count == 1 && !rig.model.isRunning)
    }

    // MARK: Lifetime

    @Test func droppingTheModelWhileTheAgentAsksCancelsTheRequest() async throws {
        let chat: AgentChat
        weak var weakModel: AgentChatViewModel?
        let host: TestHost
        do {
            let rig = try Rig([tools(ask), done])
            (chat, weakModel, host) = (rig.model.chat, rig.model, rig.host)
            rig.type("add a theme")
            rig.model.send()
            try await settle { chat.pendingAsk != nil }
        }
        try await settle { weakModel == nil }
        try await settle { !chat.isBusy }
        #expect(chat.pendingAsk == nil)
        try await settle { host.finished.count == 1 }  // the host still hears the request ended
    }

    @Test func droppingTheModelWhileAReviewRunsCancelsTheReview() async throws {
        let chat: AgentChat
        weak var weakModel: AgentChatViewModel?
        do {
            let rig = try Rig(editAndFinish + [.hang])
            rig.type("change it")
            rig.model.send()
            await rig.model.waitForRequest()
            (chat, weakModel) = (rig.model.chat, rig.model)
            rig.model.review(requestIndex: 0)
            try await settle { chat.isReviewing }
        }
        try await settle { weakModel == nil }
        try await settle { !chat.isReviewing }
    }

    @Test func droppingAHostThatOwnsItsModelWhileTheAgentAsksCancelsTheRequest() async throws {
        let chat: AgentChat
        weak var weakModel: AgentChatViewModel?
        weak var weakHost: OwningHost?
        do {
            let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("VM-\(UUID().uuidString)"))
            let project = try store.create(name: "T")
            let backend = ScriptedBackend([tools(ask), done])
            let box = ModelBox()
            let built = AgentChat(store: store, projectID: project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true },
                                  backend: { _ in backend }, clock: { Date(timeIntervalSince1970: 5_000) },
                                  onDelta: { delta in box.model?.receive(delta) })
            let host = OwningHost()
            let model = AgentChatViewModel(chat: built, host: host, store: store, projectID: project.id,
                                           composer: AttachmentComposer(stagingRoot: FileManager.default.temporaryDirectory
                                               .appendingPathComponent("vm-staging-\(UUID().uuidString)")))
            box.model = model
            host.model = model  // the host owns its model: host -> model, and the request must not close the loop
            (chat, weakModel, weakHost) = (built, model, host)
            model.draftText = "add a theme"
            model.send()
            try await settle { built.pendingAsk != nil }
        }
        try await settle { weakHost == nil && weakModel == nil }
        try await settle { !chat.isBusy }
    }
}

/// Lets the test open the app "foreground" by hand, so a run waiting on it really suspends.
@MainActor
private final class HandGate: AgentForegroundGate {
    private var waiter: CheckedContinuation<Void, any Error>?
    private var isOpen = false
    func open() { isOpen = true; waiter?.resume(); waiter = nil }
    func close() { isOpen = false }
    func waitUntilReady(for reason: AgentPauseReason) async throws {
        if isOpen { return }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter = $0 }
        } onCancel: {
            Task { @MainActor [weak self] in self?.waiter?.resume(throwing: CancellationError()); self?.waiter = nil }
        }
    }
}
