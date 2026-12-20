import SwiftUI

private struct AgentChatTopOverlayKey: EnvironmentKey {
    static var defaultValue: AnyView? { nil }
}

extension EnvironmentValues {
    var agentChatTopOverlay: AnyView? {
        get { self[AgentChatTopOverlayKey.self] }
        set { self[AgentChatTopOverlayKey.self] = newValue }
    }
}

public extension View {
    /// Content drawn over the top of the chat's transcript, under its header bar: a transient notice (a toast). Apply it
    /// to `AgentChatView` (or anything around it); it is not part of the status slot, which sits above the composer.
    func agentChatTopOverlay<Overlay: View>(@ViewBuilder _ overlay: () -> Overlay) -> some View {
        environment(\.agentChatTopOverlay, AnyView(overlay()))
    }
}
