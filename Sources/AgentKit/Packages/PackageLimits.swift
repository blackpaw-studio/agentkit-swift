import Foundation

/// Size and count caps for package archives and projects.
public struct PackageLimits: Equatable, Sendable {
    public var compressedBytes: Int
    public var extractedBytes: Int
    public var entries: Int
    /// Files and bytes one target may ship as resources; they are copied into the app bundle.
    public var resourceFiles: Int
    public var resourceBytes: Int

    public init(compressedBytes: Int = 25 << 20, extractedBytes: Int = 150 << 20, entries: Int = 10_000,
                resourceFiles: Int = 2_000, resourceBytes: Int = 25 << 20) {
        self.compressedBytes = compressedBytes; self.extractedBytes = extractedBytes; self.entries = entries
        self.resourceFiles = resourceFiles; self.resourceBytes = resourceBytes
    }

    public static let standard = PackageLimits()
    /// Packages in one project's resolution, root and transitive.
    public static let maxPackages = 20
}

/// Why an archive was refused. Messages name the reason and never echo archive content beyond a path.
public enum PackageArchiveError: Error, Equatable, Sendable, AudienceDescribing {
    case notGzip
    case unsupportedGzip(String)
    case truncated
    case corrupt(String)
    case tooLarge
    case tooManyEntries
    case badTar(String)
    case unsupportedTar(String)
    case unsafePath(String)
    case badLayout
    case io(String)

    public var message: String { description(for: .user) }

    public func description(for audience: TextAudience) -> String {
        let text = switch self {
        case .notGzip:
            LocalizedStringResource("The package download isn't a gzip archive.", bundle: .module)
        case .unsupportedGzip(let why):
            LocalizedStringResource("The package archive uses an unsupported gzip feature (\(why)).", bundle: .module)
        case .truncated:
            LocalizedStringResource("The package archive is cut short.", bundle: .module)
        case .corrupt(let why):
            LocalizedStringResource("The package archive is corrupt (\(why)).", bundle: .module)
        case .tooLarge:
            LocalizedStringResource("The package is too large (limit 25 MB compressed, 150 MB unpacked).", bundle: .module)
        case .tooManyEntries:
            LocalizedStringResource("The package has too many files (limit 10,000).", bundle: .module)
        case .badTar(let why):
            LocalizedStringResource("The package archive is malformed (\(why)).", bundle: .module)
        case .unsupportedTar(let why):
            LocalizedStringResource("The package archive uses an unsupported tar feature (\(why)).", bundle: .module)
        case .unsafePath(let path):
            LocalizedStringResource("The package archive contains an unsafe path (\(path)).", bundle: .module)
        case .badLayout:
            LocalizedStringResource("The package archive doesn't have a single top-level folder.", bundle: .module)
        case .io(let detail):
            LocalizedStringResource("Couldn't unpack the package: \(detail)", bundle: .module)
        }
        return text.string(for: audience)
    }
}
