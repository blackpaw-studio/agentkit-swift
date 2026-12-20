/// What the chat's bar and menus offer, decided without a view so it can be checked directly.
public enum AgentChatChrome {
    public enum MenuItem: Hashable, Sendable { case chats, newChat, undo }

    /// The More menu's items, in order. The chat list switches off Chats and New Chat; Undo is always there.
    public static func moreMenuItems(features: AgentChatFeatures) -> [MenuItem] {
        features.contains(.chatList) ? [.chats, .newChat, .undo] : [.undo]
    }

    /// Whether the model badge opens the model list. Without `.modelPicker` it stays a read-only label.
    public static func badgeOpensModelList(features: AgentChatFeatures, canPickModel: Bool, hasModelList: Bool) -> Bool {
        features.contains(.modelPicker) && canPickModel && hasModelList
    }
}
