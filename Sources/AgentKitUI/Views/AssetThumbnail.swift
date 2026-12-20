import AgentKit
import ImageIO
import SwiftUI

/// The tile every row leads with: 44 pt at the default text size, growing with Dynamic Type up to `maxSide`, so the
/// symbol keeps its proportions beside large text instead of overflowing a fixed square.
private struct AssetTileMetrics: DynamicProperty {
    @ScaledMetric(relativeTo: .body) private var scaled = AssetThumbnail.side
    var side: CGFloat { min(scaled, AssetThumbnail.maxSide) }
    var glyph: CGFloat { side * 0.5 }
}

/// A rounded tile with a symbol on it: what a folder, or a file with no thumbnail, shows.
public struct AssetTile: View {
    let symbol: String
    let tint: Color
    private let metrics = AssetTileMetrics()

    public init(symbol: String, tint: Color) {
        self.symbol = symbol
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary)
            Image(systemName: symbol).font(.system(size: metrics.glyph)).foregroundStyle(tint)
        }
        .frame(width: metrics.side, height: metrics.side)
        .accessibilityHidden(true)
    }
}

/// A real thumbnail for images, a symbol tile for everything else.
public struct AssetThumbnail: View {
    public nonisolated static let side: CGFloat = 44
    public nonisolated static let maxSide: CGFloat = 72
    private let metrics = AssetTileMetrics()

    let kind: AssetKind
    let url: URL
    let bytes: Int
    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    public init(kind: AssetKind, url: URL, bytes: Int) { self.kind = kind; self.url = url; self.bytes = bytes }

    public var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable().scaledToFill()
                    .frame(width: metrics.side, height: metrics.side)
                    .background(.quaternary)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                AssetTile(symbol: Self.symbol(kind), tint: .secondary)
            }
        }
        .task(id: AssetThumbnails.key(for: url, bytes: bytes)) {
            guard kind.isImage else { return }
            image = await AssetThumbnails.shared.thumbnail(for: url, bytes: bytes, scale: displayScale)
        }
    }

    public static func symbol(_ kind: AssetKind) -> String {
        switch kind {
        case .image: "photo"
        case .text: "doc.text"
        case .audio: "waveform"
        case .video: "film"
        case .font: "textformat"
        case .pdf: "doc.richtext"
        case .model: "cube"
        }
    }
}

/// Thumbnails made with ImageIO off the main thread, cached per file name, size and modification date so a replaced
/// file isn't shown stale.
actor AssetThumbnails {
    static let shared = AssetThumbnails()
    private var cache: [String: CGImage] = [:]

    static func key(for url: URL, bytes: Int) -> String {
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.lastPathComponent)|\(bytes)|\(modified)"
    }

    func thumbnail(for url: URL, bytes: Int, scale: CGFloat) async -> CGImage? {
        let key = Self.key(for: url, bytes: bytes)
        if let hit = cache[key] { return hit }
        let pixelScale = max(scale, 2)
        let made = await Task.detached(priority: .utility) { Self.render(url, scale: pixelScale) }.value
        if let made { cache[key] = made }
        return made
    }

    private static func render(_ url: URL, scale: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: AssetThumbnail.maxSide * scale,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
