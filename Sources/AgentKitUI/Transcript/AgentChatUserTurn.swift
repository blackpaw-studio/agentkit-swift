import AgentKit
import Foundation

/// A request the view model has accepted whose summary isn't in the thread yet: its prompt and the index the summary
/// will get. The transcript shows it as a live entry until `thread.requests` reaches that index.
public struct AgentChatPendingRequest: Equatable, Sendable {
    public let index: Int
    public let prompt: String
    /// Files sent with it, for its card to show while it runs.
    public var attachments: [AttachmentRef]

    public init(index: Int, prompt: String, attachments: [AttachmentRef] = []) {
        self.index = index
        self.prompt = prompt
        self.attachments = attachments
    }
}

/// What the transcript shows as one user turn: what the user typed and the files they attached, nothing the app added.
///
/// A user message in the thread carries context the user never typed (the file list, the changed-files note, notes) and
/// some carry nothing else (the continue, answer, undo and restore notes). So turns are derived from **requests**, never
/// from messages: a request records the prompt as typed and `firstMessageIndex`, the message it started or joined. After
/// an interrupted or failed send two requests can share one message, and each turn still shows its own prompt.
public struct AgentChatUserTurn: Identifiable, Equatable, Sendable {
    public enum ID: Hashable, Sendable {
        /// A finished (or failed) request, by its position in `thread.requests`.
        case request(position: Int)
        /// The request in flight, or paused on a question.
        case active
        /// A request a relaunch found cut short.
        case interrupted
    }

    public let id: ID
    /// What the user typed.
    public let prompt: String
    public let attachments: [AttachmentRef]
    /// The thread message a finished request started or joined (`firstMessageIndex`). Nil for the interrupted request
    /// and the one in flight, which have no summary yet.
    public let messageIndex: Int?

    /// The turns of a chat, oldest first: every finished request, then the interrupted one, then the one in flight
    /// (unless its summary is already in the thread).
    public static func turns(in thread: AgentThread?, active: AgentChatPendingRequest?,
                             interrupted: AgentInterruptedRequest?) -> [Self] {
        let requests = thread?.requests ?? []
        let finished = requests.enumerated().map { position, request in
            Self(id: .request(position: position), prompt: request.prompt, attachments: request.attachments ?? [],
                 messageIndex: request.firstMessageIndex)
        }
        let cut = interrupted.map { [Self(id: .interrupted, prompt: $0.prompt, attachments: [], messageIndex: nil)] } ?? []
        let live = active.flatMap { $0.index >= requests.count ? $0 : nil }
            .map { [Self(id: .active, prompt: $0.prompt, attachments: $0.attachments, messageIndex: nil)] } ?? []
        return finished + cut + live
    }
}
