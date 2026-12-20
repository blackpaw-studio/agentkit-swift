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
        guard nextModel != nil else { lastError = "No model is set for this chat."; return false }
        guard hasKeyForNextRequest else { requestAPIKey(); return false }
        var refs: [AttachmentRef] = []
        if !staged.isEmpty {
            do {
                refs = try store.attachmentStore(for: projectID).commit(staged)
            } catch let reject as AttachmentReject {
                lastError = reject.reason
                return false
            } catch {
                lastError = "Couldn't attach the files: \(error.localizedDescription)"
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
        guard nextModel != nil else { lastError = "No model is set for this chat."; return false }
        guard hasKeyForNextRequest else { requestAPIKey(); return false }
        beginRequest(pending: AgentChatPendingRequest(index: chat.nextRequestIndex, prompt: text, attachments: attachments)) {
            let model = $0.nextModel
            return try await $0.chat.send(text, attachments: attachments, model: model?.id ?? "",
                                          provider: model?.provider ?? .anthropic)
        }
        return true
    }

    /// Whether the next request is accepted now, for a caller that needs to decide before it starts one.
    private func prepareToStart() {
        needsKey = false
        lastError = nil
        didUndo = false
    }

    private func beginRequest(pending request: AgentChatPendingRequest, skippingLog: Int = 0,
                              _ body: @escaping (AgentChatViewModel) async throws -> AgentRequestSummary?) {
        prepareToStart()
        pending = request
        isRunning = true
        sendTask = Task { [weak self] in await self?.perform(skippingLog: skippingLog, body) }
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
        beginRequest(pending: AgentChatPendingRequest(index: cut.index, prompt: cut.prompt)) { try await $0.chat.continueInterrupted() }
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
                     skippingLog: failed.progress.log.count) { try await $0.chat.retryFailed() }
    }

    /// Answers the agent's questions. While its request is live this resumes it; after a relaunch it continues the
    /// paused request in a new run. Ignored with no question pending.
    public func answer(_ answers: [AgentAnswer]) {
        guard chat.pendingAsk != nil, unusableReason == nil else { return }
        if isRunning {
            Task { [weak self] in
                guard let self else { return }
                do { _ = try await chat.answer(answers) } catch { handle(error) }
            }
            return
        }
        guard let paused = chat.thread?.pendingRequest else { return }
        beginRequest(pending: AgentChatPendingRequest(index: paused.index, prompt: paused.prompt),
                     skippingLog: paused.progress.log.count) { try await $0.chat.answer(answers) }
    }

    /// Continues a request that was waiting to run the app when the app was killed. Ignored with nothing paused.
    public func resumePaused() {
        guard !isBusy, pendingPause != nil, unusableReason == nil, let paused = chat.thread?.pendingRequest else { return }
        beginRequest(pending: AgentChatPendingRequest(index: paused.index, prompt: paused.prompt),
                     skippingLog: paused.progress.log.count) { try await $0.chat.resumePaused() }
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
            lastError = "Your unsaved edits couldn't be saved, so nothing was undone. Fix the problem shown in the editor and try again."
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

    private func perform(skippingLog: Int, _ body: (AgentChatViewModel) async throws -> AgentRequestSummary?) async {
        guard !Task.isCancelled else {
            finish()
            await host?.requestDidFinish(nil)
            return
        }
        stream = AgentStreamText()
        flushedCount = skippingLog
        previousRunner = chat.currentRunner
        requestToken = UUID()
        isTrackingLog = true
        isTrackingAsk = true
        await host?.requestWillStart()
        observeLog(requestToken)
        observeAsk(requestToken)
        do {
            if let summary = try await body(self) { await complete(summary) } else { await finishReturningSteer() }
        } catch {
            isTrackingLog = false
            handle(error)
            await finishReturningSteer()
        }
    }

    private func complete(_ summary: AgentRequestSummary) async {
        isTrackingLog = false
        logChanged()
        if summary.index == 0 { titleActiveChatIfNeeded() }
        let steer = takeUndeliveredSteer()
        // `isRunning` goes false before the host's follow-up (the build launch), but the previews wait for that too.
        turnsWrappingUp += 1
        defer { turnsWrappingUp -= 1 }
        finish()
        await host?.requestDidFinish(summary)
        apply(steer)
    }

    /// A request that ended without a summary (it failed before or during the run): its queued text goes back.
    func finishReturningSteer() async {
        let steer = takeUndeliveredSteer()
        turnsWrappingUp += 1
        defer { turnsWrappingUp -= 1 }
        finish()
        await host?.requestDidFinish(nil)
        apply(steer)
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
        let contents = try? store.read(file: name, in: projectID)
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
