/// Which part of the chat is in front, apart from the transcript. The chat view presents the matching screen; a host
/// (or a screenshot scene) can set it to open one.
public enum AgentChatRoute: Hashable, Sendable {
    case transcript
    /// The chat list sheet.
    case chats
    /// The model list pushed from an empty chat.
    case modelPicker
    /// "Start a New Chat?"
    case confirmNewChat
    /// "Undo Agent Changes?"
    case confirmUndo
}
