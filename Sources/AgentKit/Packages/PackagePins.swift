import Foundation

/// How the package messages name the person's app.
public struct PackagePinsWording: Equatable, Hashable, Sendable {
    /// As in "A package this app uses …".
    public let thisApp: String
    /// As in "… so the app can't be built with it."
    public let theApp: String

    public init(thisApp: String = "this app", theApp: String = "the app") { self.thisApp = thisApp; self.theApp = theApp }

    public static let `default` = PackagePinsWording()
}

public struct PackagePinsError: AudienceDescribing, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// No connection, or it took too long.
        case offline
        /// GitHub answered, but not now.
        case busy
        /// The release is gone, or is no longer what was pinned.
        case gone
        case unreadableList
        case disk(String)
    }

    public let kind: Kind
    public let wording: PackagePinsWording

    public init(_ kind: Kind, wording: PackagePinsWording = .default) { self.kind = kind; self.wording = wording }

    public static let offline = PackagePinsError(.offline)
    public static let busy = PackagePinsError(.busy)
    public static let gone = PackagePinsError(.gone)
    public static let unreadableList = PackagePinsError(.unreadableList)
    public static func disk(_ reason: String) -> PackagePinsError { PackagePinsError(.disk(reason)) }

    /// For the person. The AI can't do anything about any of these; a host that tells it anyway asks for `.model`.
    public func description(for audience: TextAudience) -> String {
        // The default wording has its own whole sentences; a host's own words go in as they are.
        let isDefault = wording == .default
        let text: LocalizedStringResource
        switch kind {
        case .offline:
            text = LocalizedStringResource("A package couldn't be downloaded. Connect to the internet, then try again.", bundle: .module)
        case .busy:
            text = isDefault
                ? LocalizedStringResource("A package this app uses couldn't be downloaded right now. Try again later.", bundle: .module)
                : LocalizedStringResource("A package \(wording.thisApp) uses couldn't be downloaded right now. Try again later.",
                                          bundle: .module)
        case .gone:
            text = isDefault
                ? LocalizedStringResource("A package this app uses isn't available any more, so the app can't be built with it.",
                                          bundle: .module)
                : LocalizedStringResource("A package \(wording.thisApp) uses isn't available any more, so \(wording.theApp) can't be built with it.",
                                          bundle: .module)
        case .unreadableList:
            text = isDefault
                ? LocalizedStringResource("The list of packages this app uses can't be read.", bundle: .module)
                : LocalizedStringResource("The list of packages \(wording.thisApp) uses can't be read.", bundle: .module)
        case .disk(let reason): return reason
        }
        return text.string(for: audience)
    }
}

/// Makes sure that the sources of a project's pinned packages are on the device before a build. They are kept in Caches, which
/// iOS may empty at any time.
///
/// Only what the project's own `Packages.resolved` pins is ever fetched, at the release and commit it names. Nothing is
/// resolved again, and the file isn't written.
public struct PackagePins: Sendable {
    private let setup: PackageSetup
    private let wording: PackagePinsWording
    public init(setup: PackageSetup, wording: PackagePinsWording = .default) { self.setup = setup; self.wording = wording }

    /// Throws `PackagePinsError`, or `CancellationError` when its task was cancelled.
    public func ensureAll(in projectDirectory: URL) async throws {
        guard let resolved = try? PackagesResolved.load(from: projectDirectory) else { throw failure(.unreadableList) }
        // All of them first, so a list that was tampered with fetches nothing.
        let pinned = try resolved.pins.map(release)
        for (identity, tag) in pinned {
            try Task.checkCancellation()
            try await ensure(identity, tag)
        }
    }

    private func failure(_ kind: PackagePinsError.Kind) -> PackagePinsError { PackagePinsError(kind, wording: wording) }

    private func release(_ pin: PackagesResolved.Pin) throws -> (PackageIdentity, PackageTag) {
        guard let identity = try? PackageURL.normalize(pin.url), let version = SemanticVersion(tag: pin.tag) else { throw failure(.unreadableList) }
        return (identity, PackageTag(name: pin.tag, version: version, commit: pin.commit?.lowercased()))
    }

    private func ensure(_ identity: PackageIdentity, _ tag: PackageTag) async throws {
        if let entry = setup.store.existingEntry(for: identity, tag: tag) {
            if Self.matches(entry, tag) { return }
            try? FileManager.default.removeItem(at: entry.directory)   // the same release, from another commit
        }
        let entry: PackageSourceStore.Entry
        do {
            // Without the pinned commit, so that the entry has only what the archive itself says.
            entry = try await setup.store.ensure(identity, tag: PackageTag(name: tag.name, version: tag.version, commit: nil), from: setup.source)
        } catch { throw plain(error) }
        guard Self.matches(entry, tag) else {
            try? FileManager.default.removeItem(at: entry.directory)
            throw failure(.gone)
        }
    }

    /// A release can be moved to other code after it was pinned.
    private static func matches(_ entry: PackageSourceStore.Entry, _ tag: PackageTag) -> Bool {
        tag.commit == nil || entry.commit?.lowercased() == tag.commit
    }

    private func plain(_ error: any Error) -> any Error {
        switch error {
        case is CancellationError, PackageSourceError.cancelled: CancellationError()
        case PackageSourceError.network, PackageSourceError.timedOut: failure(.offline)
        case PackageSourceError.rateLimited, PackageSourceError.badResponse: failure(.busy)
        case PackageArchiveError.io(let reason): failure(.disk(reason))
        case is PackageSourceError, is PackageArchiveError: failure(.gone)
        default: failure(.disk(error.localizedDescription))
        }
    }
}
