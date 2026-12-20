import AgentKit
import Foundation

extension AgentChatViewModel {
    /// Whether the chat can take attachments: its frozen tool list must have the attachment tools, so a chat begun
    /// before they existed offers no paperclip.
    public var supportsAttachments: Bool { AgentThread.supportsAttachments(of: chat.thread) }

    /// Where this project's attached files live, for thumbnails.
    public var attachmentDirectory: URL { store.attachmentStore(for: projectID).directory }

    /// Queues the app's screenshot as a chip in this chat's draft; the composer picks it up when it is on screen. A
    /// chat from before attachments starts a new chat first (the old one stays in the chat list). Never sends.
    public func receiveScreenshot(_ png: Data) -> IncomingAttachments.Outcome {
        if chat.thread == nil { load() }
        return incoming.receiveScreenshot(png, thread: chat.thread, isRunning: isRunning, startNewChat: {
            guard !isRunning else { return false }
            startNewChat(keepingDraft: true)
            return lastError == nil
        })
    }
}
