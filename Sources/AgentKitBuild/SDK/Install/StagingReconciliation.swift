import CryptoKit
import Foundation

/// A staging directory can outlive the index that filled it: an app update can bring another index for the same SDK
/// version, and the journal records paths only. So a resume first checks what is on disk against the index it has now.
extension StagingArea {
    private static let readBytes = 1 << 20

    /// Removes from staging whatever `index` doesn't list as it is, and returns the journal of what a resume may skip:
    /// the finished files whose bytes hash to the index's. `commit` installs the whole directory, so nothing else may
    /// stay. Runs off the caller's actor; throws `CancellationError`, changing no file's bytes, if cancelled.
    @concurrent func reconcile(with index: SDKIndex) async throws -> InstallJournal {
        guard fileSystem.fileExists(stagingURL) else { return InstallJournal() }
        let journal = try loadJournal()
        let (verified, rejected) = try survey(against: index, finished: journal.completed)
        let kept = InstallJournal(completed: verified)
        // Saved before anything is removed: the journal, which other app versions read, must not list a missing file.
        if kept != journal { try saveJournal(kept) }
        // Not `fileSystem.removeItem`, which leaves a link that leads nowhere.
        for url in rejected { try FileManager.default.removeItem(at: url) }
        return kept
    }

    /// Walks staging without following links. A link the index lists stays: the writer makes it again.
    private func survey(against index: SDKIndex, finished: Set<String>) throws -> (verified: Set<String>, rejected: [URL]) {
        let root = stagingURL.resolvingSymlinksInPath()
        guard let walk = FileManager.default.enumerator(atPath: root.path) else { throw StagingError.io(root.lastPathComponent) }
        let files = Dictionary(index.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let links = Set(index.entries.filter { $0.kind == .symlink }.map(\.path))
        let directories = index.directoryPaths
        var buffer = [UInt8](repeating: 0, count: Self.readBytes)
        var verified: Set<String> = []
        var rejected: [URL] = []
        while let path = walk.nextObject() as? String {
            try Task.checkCancellation()
            let url = root.appendingPathComponent(path, isDirectory: false)
            switch walk.fileAttributes?[.type] as? FileAttributeType {
            case .typeDirectory?:
                if directories.contains(path) { continue }
                walk.skipDescendants()
            case .typeSymbolicLink?:
                if links.contains(path) { continue }
            case .typeRegular?:
                if path == Self.journalName { continue }
                if finished.contains(path), let entry = files[path], try holds(entry, at: url, buffer: &buffer) {
                    verified.insert(path)
                    continue
                }
            default:
                break
            }
            rejected.append(url)
        }
        return (verified, rejected)
    }

    /// Whether the file has the entry's bytes, giving it the entry's mode. False if it can't be read.
    private func holds(_ entry: SDKIndex.Entry, at url: URL, buffer: inout [UInt8]) throws -> Bool {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            guard count >= 0 else { return false }
            if count == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<count])) }
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return digest == entry.sha256 && fchmod(fd, entry.stagedMode) == 0
    }
}

private extension SDKIndex {
    /// The listed directories and every directory above an entry.
    var directoryPaths: Set<String> {
        var paths = Set(entries.filter { $0.kind == .dir }.map(\.path))
        for entry in entries {
            var path = entry.path[...]
            while let slash = path.lastIndex(of: "/") {
                path = path[..<slash]
                paths.insert(String(path))
            }
        }
        return paths
    }
}
