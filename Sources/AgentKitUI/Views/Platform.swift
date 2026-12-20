import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Where iOS and macOS differ. The chat UI targets iOS; these keep the package building for macOS.

extension Color {
    static var separatorLine: Color {
        #if canImport(UIKit)
        Color(uiColor: .separator)
        #else
        Color(nsColor: .separatorColor)
        #endif
    }

    static var groupedBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    /// Text and symbols on the accent color: white in light and dark alike, the way the accent stays saturated in both.
    static var onAccent: Color { .white }

    /// The fill behind chips, code blocks and unselected options.
    static var tertiaryFill: Color {
        #if canImport(UIKit)
        Color(uiColor: .tertiarySystemFill)
        #else
        Color(nsColor: .quaternaryLabelColor).opacity(0.5)
        #endif
    }

    /// Secondary-to-quaternary text, for muted log rows.
    static var tertiaryText: Color {
        #if canImport(UIKit)
        Color(uiColor: .tertiaryLabel)
        #else
        Color(nsColor: .tertiaryLabelColor)
        #endif
    }
}

extension View {
    @ViewBuilder func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    @ViewBuilder func insetGroupedListStyle() -> some View {
        #if os(iOS)
        listStyle(.insetGrouped)
        #else
        listStyle(.inset)
        #endif
    }
}

extension SearchFieldPlacement {
    /// The search field in the navigation bar, always showing (iOS); the platform default elsewhere.
    static var alwaysVisibleSearchField: SearchFieldPlacement {
        #if os(iOS)
        .navigationBarDrawer(displayMode: .always)
        #else
        .automatic
        #endif
    }
}

/// The system pasteboard's images, for Paste Image. Nothing to read where there is no pasteboard API.
enum SystemPasteboardAccess {
    static var hasImages: Bool {
        #if canImport(UIKit)
        UIPasteboard.general.hasImages
        #else
        false
        #endif
    }
}

/// Copying text to the system pasteboard.
enum Pasteboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
