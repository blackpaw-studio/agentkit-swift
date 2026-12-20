import SwiftUI

/// The default for `AgentChatView`'s toolbar slot: no items at all (not a blank one).
public struct AgentChatNoToolbar: ToolbarContent {
    public init() {}

    private static let hasItems = false

    public var body: some ToolbarContent {
        if Self.hasItems {
            ToolbarItem(placement: .automatic) { EmptyView() }
        }
    }
}
