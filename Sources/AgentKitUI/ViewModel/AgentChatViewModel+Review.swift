import AgentKit
import Foundation

/// Fresh-context reviews of finished requests (see `AgentChat.review`). The model owns the task, so the card's Cancel
/// and the view closing behave like a request's. The task holds the model weakly while the review runs: releasing the
/// model cancels it.
extension AgentChatViewModel {
    /// What a request card's review control shows, given what is running or waiting.
    public func reviewState(of request: AgentRequestSummary) -> AgentReviewButtonState {
        let isLocked = isBusy || chat.pendingAsk != nil || pendingPause != nil || interrupted != nil || unusableReason != nil
        return AgentReviewButtonState.state(request: request, hasEnd: chat.reviewableRequestIndexes().contains(request.index),
                                            isLocked: isLocked, reviewingIndex: reviewingIndex)
    }

    /// Starts a review of one request. Does nothing while anything else runs or waits, or without a key.
    public func review(requestIndex: Int) {
        guard !isBusy, chat.pendingAsk == nil, pendingPause == nil, interrupted == nil, unusableReason == nil else { return }
        guard hasKeyForNextRequest else { requestAPIKey(); return }
        needsKey = false
        lastError = nil
        reviewErrors[requestIndex] = nil
        reviewingIndex = requestIndex
        reviewTask = Task { [weak self, chat] in
            do {
                try await chat.review(requestIndex: requestIndex)
            } catch is CancellationError {
                // Cancelled by the user: the earlier review, if any, stays.
            } catch {
                self?.reviewErrors[requestIndex] = error.localizedDescription
            }
            self?.reviewingIndex = nil
            self?.reviewTask = nil
        }
    }

    public func cancelReview() { reviewTask?.cancel() }

    /// Sends the selected findings to the agent as an ordinary new request. Returns false when none are selected.
    @discardableResult
    public func fixReviewFindings(of request: AgentRequestSummary, selected: Set<Int>) -> Bool {
        guard let findings = request.review?.findings,
              let prompt = AgentReviewFixPrompt.make(requestNumber: request.index + 1, findings: findings, selected: selected)
        else { return false }
        send(prompt)
        return isRunning
    }
}
