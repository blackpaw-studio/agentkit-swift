import AgentKit
import Foundation
import Observation

/// Sending, and everything that keeps a request going: the owned task, the log and question observers, the stream.
extension AgentChatViewModel {
    // MARK: Send

    /// Sends the composer's text with its staged files, or, while a request runs, adds the text to that request (it
    /// queues until the agent's next step). Returns whether it took the draft. On false the draft and the chips stay:
    /// `lastError` or `needsKey` says why when it is something the user can fix (a full project, a missing key).
    @discardableResult
    public func send() -> Bool {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if isRunning { return steerFromDraft(text) }
        guard composer.canSend(text: draftText), !isReviewing else { return false }
        guard send(text, staged: composer.readyFiles) else { return false }
        composer.sent()
        draftText = ""
        return true
    }

    /// Sends `prompt` with files staged elsewhere, moving them into the project's `Attachments/` first. On false
    /// nothing was moved and the caller keeps its text and chips.
    @discardableResult
    public func send(_ prompt: String, staged: [StagedAttachment]) -> Bool {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if chat.thread == nil { load() }
        guard !text.isEmpty, !isRunning, chat.pendingAsk == nil, unusableReason == nil else { return false }
        guard nextModel != nil else { lastError = String(localized: "No model is set for this chat.", bundle: .module); return false }
        guard hasKeyForNextRequest else { requestAPIKey(); return false }
        var refs: [AttachmentRef] = []
        if !staged.isEmpty {
            do {
                refs = try store.attachmentStore(for: projectID).commit(staged)
            } catch let reject as AttachmentReject {
                lastError = reject.reason
                return false
            } catch {
                lastError = String(localized: "Couldn't attach the files: \(error.localizedDescription)", bundle: .module)
                return false
            }
        }
        return send(text, attachments: refs)
    }

    /// Starts a request on a task this model owns. Does nothing while one runs or while the thread is unusable;
    /// returns whether it started one, so a caller holding the user's text can hand it back when it didn't.
    @discardableResult
    func send(_ prompt: String, attachments: [AttachmentRef] = []) -> Bool {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if chat.thread == nil { load() }
        guard !text.isEmpty, !isBusy, chat.pendingAsk == nil, unusableReason == nil else { return false }
        guard nextModel != nil else { lastError = String(localized: "No model is set for this chat.", bundle: .module); return false }
        guard hasKeyForNextRequest else { requestAPIKey(); return false }
        let model = nextModel
        beginRequest(pending: AgentChatPendingRequest(index: chat.nextRequestIndex, prompt: text, attachments: attachments)) {
            try await $0.send(text, attachments: attachments, model: model?.id ?? "", provider: model?.provider ?? .anthropic)
        }
        return true
    }

    /// Whether the next request is accepted now, for a caller that needs to decide before it starts one.
    private func prepareToStart() {
        needsKey = false
        lastError = nil
        didUndo = false
    }

    /// Starts the request's task. The task holds the model and the host only weakly while it waits (on the agent, on a
    /// question), so dropping the last reference to the model cancels the request (see `deinit`) even when the host
    /// owns the model; the chat is captured instead.
    private func beginRequest(pending request: AgentChatPendingRequest, skippingLog: Int = 0,
                              _ body: @escaping (AgentChat) async throws -> AgentRequestSummary?) {
        prepareToStart()
        pending = request
        isRunning = true
        let (chat, owner) = (chat, WeakModel(self, host: host))
        sendTask = Task { await Self.perform(owner: owner, chat: chat, skippingLog: skippingLog, body) }
    }

    /// Awaits the request in flight, if any. For hosts that sequence work after it, and for tests.
    public func waitForRequest() async {
        await sendTask?.value
        await reviewTask?.value
    }

    /// Continues the request a relaunch found cut short, from its saved messages, without asking for the prompt again.
    public func continueInterrupted() {
        guard !isBusy, chat.pendingAsk == nil, unusableReason == nil, let cut = chat.interrupted else { return }
        guard hasKeyForNextRequest else { requestAPIKey(); return }
        beginRequest(pending: AgentChatPendingRequest(index: cut.index, prompt: cut.prompt)) { try await $0.continueInterrupted() }
    }

    /// The failed request Retry would resume: the latest one, with nothing running, asking or paused (the same rule as
    /// sending) and a usable thread.
    public var retryableRequest: AgentFailedRequest? { isBusy || unusableReason != nil ? nil : chat.retryableRequest }

    /// Resumes the latest request after an API error from where it stopped; the card returns to its running state.
    public func retry() {
        guard let failed = retryableRequest else { return }
        guard hasKeyForNextRequest else { requestAPIKey(); return }
        reviewErrors[failed.index] = nil
        let attachments = chat.thread?.requests.last?.attachments ?? []
        beginRequest(pending: AgentChatPendingRequest(index: failed.index, prompt: failed.prompt, attachments: attachments),
                     skippingLog: failed.progress.log.count) { try await $0.retryFailed() }
    }

    /// Whether `answer(_:)` can reach the agent now. A request continued after a relaunch is `isRunning` before its run
    /// exists (the host is still starting it); answers sent in that window have nowhere to go, so the Continue button waits.
    public var isAnswerReady: Bool { !isRunning || chat.isBusy }

    /// Answers the agent's questions. While its request is live this resumes it; after a relaunch it continues the
    /// paused request in a new run. Ignored with no question pending.
    public func answer(_ answers: [AgentAnswer]) {
        guard chat.pendingAsk != nil, unusableReason == nil else { return }
        if isRunning {
            guard isAnswerReady else { return }  // the request's own `chat.answer` is about to deliver them
            Task { [weak self, chat] in
                do { _ = try await chat.answer(answers) } catch { self?.handle(error) }
            }
            return
        }
        guard let paused = chat.thread?.pendingRequest else { return }
        beginRequest(pending: AgentChatPendingRequest(index: paused.index, prompt: paused.prompt),
                     skippingLog: paused.progress.log.count) { try await $0.answer(answers) }
    }

    /// Continues a request that was waiting to run the app when the app was killed. Ignored with nothing paused.
    public func resumePaused() {
        guard !isBusy, pendingPause != nil, unusableReason == nil, let paused = chat.thread?.pendingRequest else { return }
        beginRequest(pending: AgentChatPendingRequest(index: paused.index, prompt: paused.prompt),
                     skippingLog: paused.progress.log.count) { try await $0.resumePaused() }
    }

    /// Stops the request: cancels the owned task (which reaches the model call and any request still setting up) and
    /// the running chat. The only way a request ends early. With a question waiting after a relaunch there is no run
    /// to stop, so the question is closed and the request recorded as cancelled.
    public func cancel() {
        sendTask?.cancel()
        reviewTask?.cancel()
        chat.cancel()
    }

    /// Stops the request for a reason other than the user's Cancel: the system ended the background task it ran under.
    /// Like `cancel()`, but a review (which only reads) is left alone.
    public func cancelRequest(reason: AgentCancelReason) {
        sendTask?.cancel()
        chat.cancel(reason: reason)
    }

    /// The project is being deleted: stop the run and drop the chat without writing anything into its folder.
    public func discard() {
        sendTask?.cancel()
        reviewTask?.cancel()
        chat.discard()
    }

    /// Restores the files from before the last request. Ignored while a request runs.
    public func undo() {
        guard !isBusy, chat.pendingAsk == nil else { return }
        // Undo restores files from disk, so unsaved typing must reach disk first or it would be silently lost.
        if host?.saveUnsavedEdits() == false {
            lastError = String(localized: "Your unsaved edits couldn't be saved, so nothing was undone. Fix the problem shown in the editor and try again.",
                               bundle: .module)
            return
        }
        do {
            try chat.undo()
            pruneReviewErrors()
            lastError = nil
            didUndo = true
        } catch {
            handle(error)
        }
        host?.projectFilesChanged()
    }

    // MARK: Request

    /// References that keep neither the model nor its host alive: a host that owns its model would otherwise close the
    /// loop host → model → task → host.
    struct WeakModel {
        weak var model: AgentChatViewModel?
        weak var host: (any AgentChatHost)?
        init(_ model: AgentChatViewModel, host: (any AgentChatHost)?) { (self.model, self.host) = (model, host) }
    }

    /// The request's task body. Every use of the model is a synchronous call on `owner.model` (nil once the model is gone),
    /// never held across an `await` (the host is held only for the length of one of its own calls); the chat is passed
    /// in. A request whose model is released is cancelled by its `deinit`, and still tells the host, if it lives.
    private static func perform(owner: WeakModel, chat: AgentChat, skippingLog: Int,
                                _ body: (AgentChat) async throws -> AgentRequestSummary?) async {
        guard !Task.isCancelled else {
            owner.model?.finish()
            await owner.host?.requestDidFinish(nil)
            return
        }
        owner.model?.prepareToRun(skippingLog: skippingLog)
        await owner.host?.requestWillStart()
        owner.model?.startObserving()
        do {
            if let summary = try await body(chat) {
                let steer = owner.model?.concludeRequest(summary)
                await owner.host?.requestDidFinish(summary)
                owner.model?.endWrapUp(steer)
            } else {
                await returnSteer(owner: owner)
            }
        } catch {
            owner.model?.isTrackingLog = false
            owner.model?.handle(error)
            await returnSteer(owner: owner)
        }
    }

    private func prepareToRun(skippingLog: Int) {
        stream = AgentStreamText()
        flushedCount = skippingLog
        previousRunner = chat.currentRunner
        requestToken = UUID()
        isTrackingLog = true
        isTrackingAsk = true
    }

    private func startObserving() {
        observeLog(requestToken)
        observeAsk(requestToken)
    }

    /// A finished request's bookkeeping, up to the host's follow-up (the build launch): `isRunning` goes false before
    /// it, but the previews wait for it too (`isWrappingUp`). Returns the steering text that was never delivered.
    private func concludeRequest(_ summary: AgentRequestSummary) -> AgentSteerFollowUp? {
        isTrackingLog = false
        logChanged()
        if summary.index == 0 { titleActiveChatIfNeeded() }
        let steer = takeUndeliveredSteer()
        turnsWrappingUp += 1
        finish()
        return steer
    }

    private func endWrapUp(_ steer: AgentSteerFollowUp?) {
        if let steer { apply(steer) }
        turnsWrappingUp -= 1
    }

    /// A request that ended without a summary (it failed before or during the run): its queued text goes back.
    private static func returnSteer(owner: WeakModel) async {
        let steer = owner.model?.beginWrapUp()
        await owner.host?.requestDidFinish(nil)
        owner.model?.endWrapUp(steer)
    }

    private func beginWrapUp() -> AgentSteerFollowUp? {
        let steer = takeUndeliveredSteer()
        turnsWrappingUp += 1
        finish()
        return steer
    }

    func finish() {
        isTrackingAsk = false
        host?.projectFilesChanged()
        pending = nil
        isRunning = false
    }

    // MARK: Streaming and the log

    /// Forward the chat's `onDelta` here.
    public func receive(_ delta: AgentDelta) {
        if case .toolStart = delta { liveBaselineCache = nil }  // the last write may have changed the file
        stream = stream.applying(delta, turn: chat.currentRunner?.turns ?? 0)
        guard let write = stream.liveWrite, write.countsLines, let name = write.name else { return }
        stream = stream.withLiveChange(LiveWriteChange.compute(old: liveBaseline(for: name), typed: write.contents,
                                                               isFinal: write.isFinal))
    }

    /// The file a live write will replace, read once per file name and kept for the rest of the write.
    private func liveBaseline(for name: String) -> String? {
        if let cached = liveBaselineCache, cached.name == name { return cached.contents }
        let contents = (try? store.read(file: name, in: projectID)) ?? store.rootFileText(name, in: projectID)
        liveBaselineCache = (name, contents)
        return contents
    }

    /// Re-registers after every change: `withObservationTracking` fires once per registration.
    private func observeLog(_ token: UUID) {
        withObservationTracking { _ = chat.currentRunner?.log.count; _ = chat.currentRunner?.phase } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == requestToken, isTrackingLog else { return }
                logChanged()
                observeLog(token)
            }
        }
    }

    /// Keeps the answer draft in step with the questions, and denies a network approval the host hides. Re-registers
    /// after every change, like `observeLog`.
    private func observeAsk(_ token: UUID) {
        withObservationTracking { _ = chat.pendingAsk } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == requestToken, isTrackingAsk else { return }
                syncAnswerDraft()
                denyHiddenApproval()
                observeAsk(token)
            }
        }
    }

    /// With `.networkApproval` off the card is never shown, so a request for network access is answered as denied.
    func denyHiddenApproval() {
        guard !features.contains(.networkApproval), let batch = chat.pendingAsk, batch.approval != nil else { return }
        let deny = AgentAnswer(questionID: RequestNetworkAccess.questionID, choice: RequestNetworkAccess.deny)
        answer([deny])
    }

    /// Reports the new log entries to the host, and settles the stream; runs on phase changes too, so a pause that
    /// logs nothing yet still ends the live write card.
    func logChanged() {
        guard let runner = activeRunner else { return }
        let log = runner.log
        stream = stream.settling(afterLog: log[min(flushedCount, log.count)...], phase: runner.phase)
        let fresh = Array(log[min(flushedCount, log.count)...])
        flushedCount = log.count
        host?.requestProgressDidChange(runner: runner, newEntries: fresh)
    }

    // MARK: Chats

    /// What a different chat must not inherit from this one: the error, the draft stream, the notices.
    func resetTransientState() {
        unusableReason = nil
        unusableDetail = nil
        needsKey = false
        didUndo = false
        pending = nil
        stream = AgentStreamText()
        previousRunner = nil
        reviewErrors = [:]
    }

    /// Review errors belong to a request of the current thread; drop those whose request no longer exists (undo).
    private func pruneReviewErrors() {
        let existing = Set(chat.thread?.requests.map(\.index) ?? [])
        reviewErrors = reviewErrors.filter { existing.contains($0.key) }
    }
}
