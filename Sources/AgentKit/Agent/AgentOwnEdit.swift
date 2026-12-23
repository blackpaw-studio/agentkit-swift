import Foundation

/// A tracked file one of the agent's tools changed, as that tool left it. The chat takes it into the thread's baseline,
/// so the agent's own edits are never taken for the user's, even when the app is killed mid-request.
struct AgentOwnEdit: Equatable, Sendable {
    /// A source or root file's name, or a test's path (`Tests/<name>.swift`).
    let name: String
    /// The hash of what the agent wrote, not of what is on disk now, which the user may have changed since. Nil when the
    /// agent deleted the file.
    let hash: String?
}

extension ToolOutcome {
    /// The outcome of a tool that left `name` holding `contents`; nil for a file it deleted.
    func changing(_ name: String, to contents: String?) -> ToolOutcome {
        var copy = self
        copy.ownEdits = [AgentOwnEdit(name: name, hash: contents.map(FileHashes.hash))]
        return copy
    }

    /// The outcome of a tool the host does the work of, which may have rewritten root files: `before` and `after` are
    /// their texts by name.
    func changing(from before: [String: String], to after: [String: String]) -> ToolOutcome {
        var copy = self
        copy.ownEdits = Set(before.keys).union(after.keys).sorted().filter { before[$0] != after[$0] }
            .map { AgentOwnEdit(name: $0, hash: after[$0].map(FileHashes.hash)) }
        return copy
    }
}

extension AgentThread {
    /// Takes the agent's own changes into the hashes the user's are measured from. The other files keep theirs, so an
    /// edit the user made during the request still shows. Without hashes to compare with there is nothing to update.
    mutating func recordOwnEdits(_ edits: [AgentOwnEdit]) {
        for edit in edits {
            if edit.name.hasPrefix(ProjectLayout.testsFolder + "/") {
                testBaselineHashes?[edit.name] = edit.hash
            } else {
                baselineHashes?[edit.name] = edit.hash
            }
        }
    }
}
