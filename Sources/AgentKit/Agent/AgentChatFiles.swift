import Foundation

/// The project's files a chat compares between requests, to tell the agent what the user changed: the Swift sources and
/// the editable text root files.
struct AgentChatFiles {
    /// The Swift sources in file order. Root files are tracked, never listed.
    let order: [String]
    /// A content hash for every tracked file that is there.
    let hashes: [String: String]
    /// Root files that are there but can't be read as text (too large, not UTF-8, a link). Nothing is said about them.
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
        self.unreadable = unreadable
        tracked = Set(editable)
        hashes = FileHashes.compute(contents)
    }

    func changes(since baseline: [String: String]?) -> FileHashes.Changes {
        // An unreadable file isn't a deleted one, and neither is a root file the app no longer enables.
        let comparable = baseline?.filter { name, _ in
            (name.hasSuffix(".swift") || tracked.contains(name)) && !unreadable.contains(name)
        }
        return FileHashes.changes(baseline: comparable, current: hashes)
    }
}
