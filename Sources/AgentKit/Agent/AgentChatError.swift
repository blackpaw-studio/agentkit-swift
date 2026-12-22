import Foundation

public enum AgentChatError: Error, Equatable, Sendable {
    /// A request is running; sending, undoing and starting a new chat wait for it.
    case busy
    /// The snapshot counter can't advance; the thread is unusable, so start a New chat.
    case snapshotCounterExhausted
    /// The agent is waiting for answers to its questions; answer them (or cancel) first.
    case awaitingAnswer
    /// `answer` was called with no question pending.
    case noPendingQuestion
    /// The answers don't fit the pending questions (a bug in the answering UI); the question stays pending.
    case invalidAnswers(String)
    /// The agent is waiting for the app to come to the foreground; resume it (or cancel) first.
    case paused
    /// `resumePaused` was called with nothing paused.
    case noPausedRequest
    /// `continueInterrupted` was called with no interrupted request.
    case noInterruptedRequest
    /// `retryFailed` was called with no failed request to resume (none, or a newer message moved the chat on).
    case noFailedRequest
    /// `review` was called for a request that can't be reviewed: unknown, changed nothing, or its files are gone.
    case reviewUnavailable
    /// `pickModel` was called after the chat's first request: its model is fixed from then on.
    case modelLocked
}

/// Why a request is being cancelled.
public enum AgentCancelReason: Equatable, Sendable {
    case user
    /// The system ended the background task the request was running under. It is cancelled exactly like the user's
    /// Cancel, and its log says so.
    case backgroundExpired
}

extension AgentThreadError: AudienceDescribing {
    public func description(for audience: TextAudience) -> String {
        let text = switch self {
        case .corrupt, .invalidStructure: LocalizedStringResource("This chat's history couldn't be read. Start a new chat; your project files aren't affected.", bundle: .module)
        case .unsupportedSchema: LocalizedStringResource("This chat was saved by a newer version of the app. Start a new chat; your project files aren't affected.", bundle: .module)
        }
        return text.string(for: audience)
    }

    /// The technical reason, for logs and a "Copy Details" button. Never shown as the message.
    public var diagnosticDetail: String {
        switch self {
        case .corrupt(let detail): "Saved chat damaged: \(detail)"
        case .invalidStructure(let detail): "Saved chat out of order: \(detail)"
        case .unsupportedSchema(let version): "Saved chat format \(version) is newer than this app supports"
        }
    }
}

extension AgentChatError: AudienceDescribing {
    public func description(for audience: TextAudience) -> String {
        let text = switch self {
        case .busy: LocalizedStringResource("The agent is already working on a request.", bundle: .module)
        case .snapshotCounterExhausted: LocalizedStringResource("This chat's undo history can't advance.", bundle: .module)
        case .awaitingAnswer: LocalizedStringResource("The agent is waiting for your answers. Answer its questions or cancel first.", bundle: .module)
        case .noPendingQuestion: LocalizedStringResource("There is no question waiting for an answer.", bundle: .module)
        case .invalidAnswers(let detail): LocalizedStringResource("Those answers don't fit the questions (\(detail)).", bundle: .module)
        case .paused: LocalizedStringResource("The agent is waiting for you to come back to test the app. Resume it or cancel first.", bundle: .module)
        case .noPausedRequest: LocalizedStringResource("There is no paused request to resume.", bundle: .module)
        case .noInterruptedRequest: LocalizedStringResource("There is no interrupted request to continue.", bundle: .module)
        case .noFailedRequest: LocalizedStringResource("There is no failed request to retry.", bundle: .module)
        case .modelLocked: LocalizedStringResource("This chat's model is fixed once its first message is sent. Start a new chat to use another.", bundle: .module)
        case .reviewUnavailable: LocalizedStringResource("That request can't be reviewed: its files from before and after are no longer saved.", bundle: .module)
        }
        return text.string(for: audience)
    }
}

extension AgentChatArchiveError: AudienceDescribing {
    public func description(for audience: TextAudience) -> String {
        let text = switch self {
        case .noActiveThread: LocalizedStringResource("There is no chat to keep.", bundle: .module)
        case .alreadyArchived: LocalizedStringResource("This chat is already in your chat list.", bundle: .module)
        case .unknownChat: LocalizedStringResource("That chat is no longer in the list.", bundle: .module)
        case .activeSlotOccupied: LocalizedStringResource("Finish or start a new chat before reopening another.", bundle: .module)
        }
        return text.string(for: audience)
    }
}

extension AgentSnapshotError: AudienceDescribing {
    public func description(for audience: TextAudience) -> String {
        let text = switch self {
        case .nothingToUndo: LocalizedStringResource("There are no agent changes left to undo.", bundle: .module)
        case .corrupt(let detail): LocalizedStringResource("The saved copy of the files is damaged (\(detail)).", bundle: .module)
        case .notFound: LocalizedStringResource("That checkpoint is no longer there.", bundle: .module)
        case .notDeletable: LocalizedStringResource("Only checkpoints you saved yourself can be deleted.", bundle: .module)
        case .undoCrossesImport: LocalizedStringResource("An import replaced the project after this change. Restore “Before import” instead.", bundle: .module)
        }
        return text.string(for: audience)
    }
}
