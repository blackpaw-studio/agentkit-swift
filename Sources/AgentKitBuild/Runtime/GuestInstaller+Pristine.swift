import Foundation
import os

/// The untouched copy of a build that Export packages. See `GuestInstaller.pristine(bundleId:)`.
public struct PristineApp: Equatable, Sendable {
    /// `<root>/Pristine/<bundleId>.app`
    public let appURL: URL
    /// `CFBundleExecutable` from the snapshot's Info.plist.
    public let executable: String
    /// `CFBundleVersion` as an integer, when it is one.
    public let buildNumber: Int?
    /// What was recorded when this build was installed; nil for a snapshot from before stamps existed, or one whose
    /// sidecar is missing, damaged, or belongs to another build.
    public let stamp: SnapshotStamp?
}

extension GuestInstaller {
    /// `<root>/Pristine`, a sibling of `Applications/` and never scanned by LiveContainer, which only reads
    /// `Applications/` and `Data/`. Nothing in it is ever patched, signed or launched.
    var pristineRootURL: URL { root.appendingPathComponent("Pristine", isDirectory: true) }

    func pristineURL(bundleId: String) -> URL {
        pristineRootURL.appendingPathComponent("\(bundleId).app", isDirectory: true)
    }

    /// The build exactly as it was handed to `install`, before LiveContainer patches the installed copy in place
    /// (it rewrites the executable to `MH_DYLIB`, clears `MH_PIE` and re-signs). Export reads this, never the install.
    public func pristine(bundleId: String) throws -> PristineApp {
        guard Self.isSafeBundleId(bundleId) else { throw GuestInstallerError.invalidBundleId }
        let url = pristineURL(bundleId: bundleId)
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isSymbolicLink != true, values.isDirectory == true, Self.isDirectChild(url, of: pristineRootURL),
              let info = Self.plist(at: url.appendingPathComponent("Info.plist")),
              let executable = info["CFBundleExecutable"] as? String
        else { throw GuestInstallerError.noSnapshot }
        let buildNumber = (info["CFBundleVersion"] as? String).flatMap(Int.init)
        return PristineApp(appURL: url, executable: executable, buildNumber: buildNumber,
                           stamp: readStamp(bundleId: bundleId, matching: buildNumber))
    }

    func stampURL(bundleId: String) -> URL {
        pristineRootURL.appendingPathComponent("\(bundleId).json")
    }

    /// The sidecar, only when it is a regular file that decodes and records the same build number as the snapshot.
    private func readStamp(bundleId: String, matching buildNumber: Int?) -> SnapshotStamp? {
        let url = stampURL(bundleId: bundleId)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isSymbolicLink != true, values.isRegularFile == true, Self.isDirectChild(url, of: pristineRootURL),
              let data = try? Data(contentsOf: url),
              let stamp = try? JSONDecoder().decode(SnapshotStamp.self, from: data),
              stamp.buildNumber == buildNumber
        else { return nil }
        return stamp
    }

    /// Clones `source` into `Pristine/<bundleId>.app`, replacing any earlier snapshot in one step: the new tree is built
    /// under a temporary name and swapped in, so a failure never leaves a half-written or missing snapshot.
    func snapshotPristine(of source: URL, bundleId: String, stamp: SnapshotStamp? = nil) throws {
        try fileManager.createDirectory(at: pristineRootURL, withIntermediateDirectories: true)
        let temporary = pristineRootURL.appendingPathComponent(temporarySnapshotName(bundleId: bundleId), isDirectory: true)
        defer { try? fileManager.removeItem(at: temporary) }
        try clone(source, to: temporary)
        let destination = pristineURL(bundleId: bundleId)
        // Two paths can't be swapped in one operation. Dropping the old sidecar first means a crash before the new one
        // lands leaves a snapshot with no stamp (unknown), never an old stamp vouching for a new build.
        try? fileManager.removeItem(at: stampURL(bundleId: bundleId))
        if (try? fileManager.attributesOfItem(atPath: destination.path)) != nil {
            _ = try fileManager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: destination)
        }
        guard let stamp else { return }
        do {
            try JSONEncoder().encode(stamp).write(to: stampURL(bundleId: bundleId), options: .atomic)
        } catch {
            host.logger("snapshot-stamp").error("couldn't write the snapshot stamp: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let snapshotTempPrefix = "."
    private static let snapshotTempSuffix = ".tmp"
    private static let snapshotTempInfix = ".app."
    /// The length of the name's last part, which keeps a UUID's shape, as Appwright's shipped names have.
    private static let snapshotTokenLength = 36

    /// This process's mark, the first 23 characters of its temporary names' tokens. It is random, so a later process
    /// doesn't share it, even one that gets the same process ID.
    static let processSnapshotMark = newSnapshotMark()
    static func newSnapshotMark() -> String { String(UUID().uuidString.prefix(23)) }

    /// `.<bundleId>.app.<mark>-<12 random characters>.tmp`
    func temporarySnapshotName(bundleId: String) -> String {
        let token = "\(snapshotMark)-\(UUID().uuidString.suffix(12))"
        return "\(Self.snapshotTempPrefix)\(bundleId)\(Self.snapshotTempInfix)\(token)\(Self.snapshotTempSuffix)"
    }

    /// Deletes temp folders a crash left mid-clone. Only entries named like a temporary snapshot (`.<id>.app.<…>.tmp`)
    /// go, and never one with this process's mark, which may be in use; finished `<id>.app` snapshots never match.
    /// `removeItem` doesn't follow symlinks.
    /// `snapshotPristine` removes its own temporary when it fails. If that removal fails too, the folder stays until
    /// the next launch's sweep.
    public func sweepAbandonedSnapshots() {
        let names = (try? fileManager.contentsOfDirectory(atPath: pristineRootURL.path)) ?? []
        for name in names where name.hasPrefix(Self.snapshotTempPrefix) && name.hasSuffix(Self.snapshotTempSuffix)
            && name.contains(Self.snapshotTempInfix) && !isOwnTemporary(name) {
            try? fileManager.removeItem(at: pristineRootURL.appendingPathComponent(name))
        }
    }

    /// Whether `name` has this installer's mark exactly where `temporarySnapshotName` puts it: at the start of the
    /// token between the last `.app.` and `.tmp`. A bundle id that happens to contain the mark doesn't count.
    private func isOwnTemporary(_ name: String) -> Bool {
        let stem = name.dropLast(Self.snapshotTempSuffix.count)
        let token = stem.suffix(Self.snapshotTokenLength)
        return token.count == Self.snapshotTokenLength && token.hasPrefix("\(snapshotMark)-")
            && stem.dropLast(Self.snapshotTokenLength).hasSuffix(Self.snapshotTempInfix)
    }

    /// Removes the snapshot, if any. Never follows a symlink: removing one deletes the link itself.
    func removePristine(bundleId: String) throws {
        try? fileManager.removeItem(at: stampURL(bundleId: bundleId))
        let url = pristineURL(bundleId: bundleId)
        guard (try? fileManager.attributesOfItem(atPath: url.path)) != nil else { return }
        try fileManager.removeItem(at: url)
    }

    /// An APFS clone (copy-on-write, so the snapshot costs no extra space until the install diverges). A clone is a
    /// separate inode, not a hard link. Falls back to a plain copy where the volume can't clone.
    private func clone(_ source: URL, to destination: URL) throws {
        if clonefile(source.path, destination.path, UInt32(CLONE_NOFOLLOW)) == 0 { return }
        try? fileManager.removeItem(at: destination)
        try fileManager.copyItem(at: source, to: destination)
    }
}
