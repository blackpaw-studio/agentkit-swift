import SwiftUI

/// Dismisses a sheet the chat presents (the chat list). iOS 26+: the system Close button (xmark). Earlier systems: a
/// "Close" text button.
struct ChatCloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if #available(iOS 26, macOS 26, *) {
            Button(role: .close) { dismiss() }
        } else {
            Button(String(localized: "Close", bundle: .module)) { dismiss() }
        }
    }
}
