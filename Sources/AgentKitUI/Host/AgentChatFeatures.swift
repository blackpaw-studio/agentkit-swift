/// The parts of the chat a host can switch off. `AgentChatView` shows all of them by default.
public struct AgentChatFeatures: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// The chat list, with New Chat and Chats in the More menu. Off: a single thread.
    public static let chatList = AgentChatFeatures(rawValue: 1 << 0)
    /// Picking a model for an empty chat. Off: the model badge stays, read-only.
    public static let modelPicker = AgentChatFeatures(rawValue: 1 << 1)
    /// The card where the agent asks to use a network domain. Off: such a request is answered as denied.
    public static let networkApproval = AgentChatFeatures(rawValue: 1 << 2)

    public static let all: AgentChatFeatures = [.chatList, .modelPicker, .networkApproval]
}
