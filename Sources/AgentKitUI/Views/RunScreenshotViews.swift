import AgentKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

private struct ScreenshotStoreKey: EnvironmentKey {
    static let defaultValue: (any ScreenshotStore)? = nil
}

extension EnvironmentValues {
    /// Where the feed finds the screenshots the agent took; nil where there are none to show (the thumbnail falls back to a symbol).
    var screenshotStore: (any ScreenshotStore)? {
        get { self[ScreenshotStoreKey.self] }
        set { self[ScreenshotStoreKey.self] = newValue }
    }
}

/// Loads a stored screenshot off the main actor. Nil while loading, and when the file is gone.
private struct StoredScreenshot {
    static func load(_ ref: ScreenshotRef, from store: (any ScreenshotStore)?) async -> PlatformImage? {
        guard let store else { return nil }
        return await Task.detached(priority: .utility) { store.read(ref).flatMap(PlatformImage.init(data:)) }.value
    }
}

#if canImport(UIKit)
typealias PlatformImage = UIImage
#else
typealias PlatformImage = NSImage
#endif

private extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

/// What the agent saw when it ran the app: a small picture on the run's row. Tapping opens it full size.
struct RunScreenshotThumbnail: View {
    let ref: ScreenshotRef
    /// Which of a run's pictures this is (1-based) and how many it took; nil for a run's only picture.
    var position: (index: Int, of: Int)?
    @Environment(\.screenshotStore) private var store
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 44
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: PlatformImage?
    @State private var isShowingViewer = false

    /// The separator color, which reads in light mode. In dark it is barely lighter than the card behind a black
    /// screenshot, so the hairline is a light, translucent stroke there.
    private var edge: Color { colorScheme == .dark ? Color.white.opacity(0.3) : Color.separatorLine }

    private var label: String {
        // Run ids are "app-run-N"; anything else is shown as it is.
        let number = ref.run.hasPrefix("app-run-") ? String(ref.run.dropFirst("app-run-".count)) : nil
        guard let position else {
            guard let number else { return String(localized: "Screenshot from \(ref.run)", bundle: .module) }
            return String(localized: "Screenshot from run \(number)", bundle: .module)
        }
        let index = String(position.index), total = String(position.of)
        guard let number else { return String(localized: "Screenshot \(index) of \(total) from \(ref.run)", bundle: .module) }
        return String(localized: "Screenshot \(index) of \(total) from run \(number)", bundle: .module)
    }

    var body: some View {
        Button { isShowingViewer = true } label: { thumbnail }
            .buttonStyle(.plain)
            .accessibilityLabel(label) // l10n: label
            .accessibilityHint(Text("Shows what the agent saw", bundle: .module))
            .accessibilityAddTraits(.isImage)
            .task(id: ref.file) { image = await StoredScreenshot.load(ref, from: store) }
            .sheet(isPresented: $isShowingViewer) { ScreenshotViewer(ref: ref, title: label) }
    }

    @ViewBuilder private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if let image {
                Image(platformImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary).imageScale(.medium)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
            }
        }
        .frame(width: height * CGFloat(max(ref.width, 1)) / CGFloat(max(ref.height, 1)), height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(edge, lineWidth: 1))
    }
}

/// The screenshot full size, scaled to fit.
struct ScreenshotViewer: View {
    let ref: ScreenshotRef
    let title: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.screenshotStore) private var store
    @State private var image: PlatformImage?
    @State private var didFail = false

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    Image(platformImage: image).resizable().scaledToFit().padding()
                        .accessibilityLabel(Text("What the agent saw", bundle: .module))
                } else if didFail {
                    ContentUnavailableView(String(localized: "Screenshot unavailable", bundle: .module), systemImage: "photo",
                                           description: Text("The file is no longer on this device.", bundle: .module))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.groupedBackground)
            .navigationTitle(title) // l10n: RunScreenshotThumbnail
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done", bundle: .module)) { dismiss() } } }
        }
        .task {
            image = await StoredScreenshot.load(ref, from: store)
            didFail = image == nil
        }
    }
}
