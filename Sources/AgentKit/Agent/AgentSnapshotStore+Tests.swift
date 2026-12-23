import Foundation

/// A checkpoint's copy of the project's `Tests/` folder. `tests.json` says it was looked at, so a restore can tell "there
/// were none" (remove the folder) from "wasn't recorded" (leave it): a checkpoint taken before tests were covered, or a
/// folder made with `folderFiles`, changes nothing there. Everything in the folder is kept, not only its Swift files.
extension AgentSnapshotStore {
    static let testsRecordName = "tests.json"

    private struct TestsRecord: Codable {
        /// False when the project had no `Tests/`; an empty folder is present and has no files.
        let isPresent: Bool
        /// Paths relative to `Tests/`. Only compared with the copy, never used to reach a file.
        let files: [String]
    }

    /// What a restore does to `Tests/`.
    enum TestsRestore {
        case leave
        /// Swap in this folder, staged beside the project's; nil removes the project's.
        case replace(staged: URL?)

        var staged: URL? { if case .replace(let staged) = self { staged } else { nil } }
    }

    private var testsDirectory: URL { projectDirectory.appendingPathComponent(ProjectLayout.testsFolder) }

    /// Whether the project has a `Tests/` folder. Anything else under that name, a link included, throws.
    private func hasTestsFolder() throws -> Bool {
        var info = stat()
        guard lstat(testsDirectory.path, &info) == 0 else {
            guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return false
        }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            throw AgentSnapshotError.corrupt("\(ProjectLayout.testsFolder) isn't a plain folder")
        }
        return true
    }

    /// Writes the tests into a checkpoint's `folder`. Throws on a link or an odd kind of entry, as for assets: a
    /// checkpoint that silently left something out would lose it later.
    func keepTests(in folder: URL) throws {
        let isPresent = try hasTestsFolder()
        let tree = isPresent ? try FolderTree.read(testsDirectory, as: .tests) : FolderTree(folders: [], files: [])
        if isPresent { try tree.clone(from: testsDirectory, to: folder.appendingPathComponent(ProjectLayout.testsFolder)) }
        try JSONEncoder().encode(TestsRecord(isPresent: isPresent, files: tree.files))
            .write(to: folder.appendingPathComponent(Self.testsRecordName))
    }

    /// Reads and validates `folder`'s tests and stages what a restore will put in place. Nothing in the project's own
    /// `Tests/` changes. `undoPolicy`: see `prepare(_:stagingAssets:undoPolicy:)`.
    func stageTests(from folder: URL, undoPolicy: ToolPolicy?) throws -> TestsRestore {
        guard let kept = try keptTests(in: folder) else { return .leave }
        let isPresentNow = try hasTestsFolder()
        guard let undoPolicy else {
            guard let tree = kept.tree else { return .replace(staged: nil) }
            return .replace(staged: try stageTests { try tree.clone(from: kept.directory, to: $0) })
        }
        // The agent's tools reach only `Tests/<name>.swift`. Everything else there goes back as it is now.
        func isAgents(_ file: String) -> Bool {
            let path = "\(ProjectLayout.testsFolder)/\(file)"
            return (try? store.projectPath(path))?.isTest == true && undoPolicy.allowsChanges(to: path)
        }
        let now = isPresentNow ? try FolderTree.read(testsDirectory, as: .tests) : FolderTree(folders: [], files: [])
        let users = FolderTree(folders: now.folders, files: now.files.filter { !isAgents($0) })
        let agents = FolderTree(folders: [], files: (kept.tree?.files ?? []).filter(isAgents))
        guard kept.tree != nil || !users.isEmpty else { return .replace(staged: nil) }
        return .replace(staged: try stageTests {
            try users.clone(from: testsDirectory, to: $0)
            try agents.clone(from: kept.directory, to: $0)
        })
    }

    private func stageTests(_ fill: (URL) throws -> Void) throws -> URL {
        let staging = projectDirectory.appendingPathComponent("\(ProjectLayout.testsFolder).restore-\(UUID().uuidString)")
        do { try fill(staging) } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        return staging
    }

    func restoreTests(_ restore: TestsRestore) throws {
        guard case .replace(let staged) = restore else { return }
        try Self.swap(staged, into: testsDirectory)
    }

    /// How many files under `Tests/` differ between the project now and `folder`; none when it didn't record them.
    func testsDifferences(from folder: URL) throws -> Int {
        guard let kept = try keptTests(in: folder) else { return 0 }
        return Self.differences(between: testsDirectory, and: kept.directory, as: .tests)
    }

    /// Whether every test a folder made by `write(to:)` recorded is still in it.
    static func hasRecordedTests(_ folder: URL) -> Bool {
        do { _ = try keptTests(in: folder); return true } catch { return false }
    }

    private func keptTests(in folder: URL) throws -> (directory: URL, tree: FolderTree?)? { try Self.keptTests(in: folder) }

    /// The copy in `folder`, checked against its record: nil when tests weren't recorded, a nil `tree` when there were none.
    private static func keptTests(in folder: URL) throws -> (directory: URL, tree: FolderTree?)? {
        guard let data = try optionalFile(folder.appendingPathComponent(testsRecordName)) else { return nil }
        let record = try reading(testsRecordName) { try JSONDecoder().decode(TestsRecord.self, from: data) }
        let copy = folder.appendingPathComponent(ProjectLayout.testsFolder)
        guard record.isPresent else { return (copy, nil) }
        guard fileType(copy) == .typeDirectory else { throw AgentSnapshotError.corrupt("\(ProjectLayout.testsFolder) is missing") }
        let tree = try FolderTree.read(copy, as: .tests)
        if let missing = Set(record.files).subtracting(tree.files).min() {
            throw AgentSnapshotError.corrupt("\(ProjectLayout.testsFolder)/\(missing) is missing")
        }
        return (copy, tree)
    }
}
