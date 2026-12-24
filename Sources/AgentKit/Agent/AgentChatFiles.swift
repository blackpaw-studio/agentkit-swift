import Foundation

/// The project's files a chat compares between requests, to tell the agent what the user changed: the Swift sources,
/// the editable text root files and the test files.
struct AgentChatFiles {
    /// The Swift sources in file order. Root files and tests are tracked, never listed.
    let order: [String]
    /// A content hash for every source and tracked root file that is there.
    let hashes: [String: String]
    /// The same for `Tests/`, by path (`Tests/<name>.swift`).
    let testHashes: [String: String]
    /// Root files and tests that are there but can't be read as text (too large, not UTF-8, a link). Nothing is said about them.
    private let unreadable: Set<String>
    private let tracked: Set<String>

    init(store: ProjectStore, projectID: UUID) throws {
        order = try store.load(projectID).fileOrder
        var contents: [String: String] = [:]
        for name in order { contents[name] = try store.read(file: name, in: projectID) }
        var unreadable: Set<String> = []
        let editable = store.rootFiles.filter(\.isAgentEditable).map(\.name)
        for name in editable {
            if let text = store.rootFileText(name, in: projectID) {
                contents[name] = text
            } else if (try? RootFileEntry.at(name, in: store.directory(projectID))) != .absent {
                unreadable.insert(name)
            }
        }
        var tests: [String: String] = [:]
        for path in (try? store.testFiles(of: projectID)) ?? [] {
            if let text = try? store.read(path: path, in: projectID) { tests[path] = text } else { unreadable.insert(path) }
        }
        testHashes = FileHashes.compute(tests)
        self.unreadable = unreadable
        tracked = Set(editable)
        hashes = FileHashes.compute(contents)
    }

    /// What changed since `thread`'s last turn. A thread saved before tests were compared says nothing about them, so
    /// none is reported: the ones that are there may be the agent's own.
    func changes(since thread: AgentThread) -> FileHashes.Changes {
        // An unreadable file isn't a deleted one, and neither is a root file the app no longer enables.
        let sources = thread.baselineHashes?.filter { name, _ in
            (name.hasSuffix(".swift") || tracked.contains(name)) && !unreadable.contains(name)
        }
        let tests = thread.testBaselineHashes?.filter { path, _ in !unreadable.contains(path) }
        let inSources = FileHashes.changes(baseline: sources, current: hashes)
        let inTests = FileHashes.changes(baseline: tests, current: testHashes)
        return FileHashes.Changes(added: inSources.added + inTests.added, modified: inSources.modified + inTests.modified,
                                  deleted: inSources.deleted + inTests.deleted)
    }
}

extension AgentThread {
    /// Makes `files` what the next request's changes are measured from; nil (they couldn't be read) keeps the last ones.
    /// A file `isKept` picks, there or not, stays measured from the last one, so what the user did to it is still told of.
    mutating func setBaseline(_ files: AgentChatFiles?, keeping isKept: (String) -> Bool = { _ in false }) {
        guard let files else { return }
        baselineHashes = Self.baseline(files.hashes, keeping: isKept, of: baselineHashes)
        testBaselineHashes = Self.baseline(files.testHashes, keeping: isKept, of: testBaselineHashes)
    }

    private static func baseline(_ now: [String: String], keeping isKept: (String) -> Bool, of last: [String: String]?) -> [String: String] {
        guard let last else { return now }
        return now.filter { !isKept($0.key) }.merging(last.filter { isKept($0.key) }) { now, _ in now }
    }
}
