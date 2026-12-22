/// What the chat's bar and menus offer, decided without a view so it can be checked directly.
public enum AgentChatChrome {
    public enum MenuItem: Hashable, Sendable { case chats, newChat, undo }

    /// The More menu's items, in order. `.chatList` adds Chats and New Chat; `.undo` adds Undo.
    public static func moreMenuItems(features: AgentChatFeatures) -> [MenuItem] {
        (features.contains(.chatList) ? [.chats, .newChat] : []) + (features.contains(.undo) ? [.undo] : [])
    }

    /// Whether the More button is drawn: only when the menu has something in it.
    public static func showsMoreMenu(features: AgentChatFeatures) -> Bool {
        !moreMenuItems(features: features).isEmpty
    }

    /// The empty chat's description. It mentions undoing requests only when the host offers `.undo`.
    public static func emptyIntro(features: AgentChatFeatures) -> String {
        features.contains(.undo)
            ? String(localized: "The agent reads this project, edits its files, builds it on this iPhone and fixes compile errors. You can undo each request.",
                     bundle: .module)
            : String(localized: "The agent reads this project, edits its files, builds it on this iPhone and fixes compile errors.",
                     bundle: .module)
    }

    /// Whether the model badge opens the model list. Without `.modelPicker` it stays a read-only label.
    public static func badgeOpensModelList(features: AgentChatFeatures, canPickModel: Bool, hasModelList: Bool) -> Bool {
        features.contains(.modelPicker) && canPickModel && hasModelList
    }
}
