import Foundation

/// A tracked file one of the agent's tools changed, as that tool left it. The chat takes it into the thread's baseline,
/// so the agent's own edits are never taken for the user's, even when the app is killed mid-request.
struct AgentOwnEdit: Equatable, Sendable {
    /// A source or root file's name, or a test's path (`Tests/<name>.swift`).
    let name: String
    /// The hash of the text the write replaced, which may hold an edit of the user's; nil when there was none to read.
    let replacedHash: String?
    /// The hash of what the agent wrote, not of what is on disk now, which the user may have changed since. Nil when the
    /// agent deleted the file.
    let hash: String?
}

extension ToolOutcome {
    /// The outcome of a tool that left `name` holding `contents` (nil when it deleted the file) in place of `old` (nil
    /// when there was no text to read).
    func changing(_ name: String, from old: String?, to contents: String?) -> ToolOutcome {
        var copy = self
        copy.ownEdits = [AgentOwnEdit(name: name, from: old, to: contents)]
        return copy
    }

    /// The outcome of a tool the host does the work of, which may have rewritten root files: `before` and `after` are
    /// their texts by name.
    func changing(from before: [String: String], to after: [String: String]) -> ToolOutcome {
        var copy = self
        copy.ownEdits = Set(before.keys).union(after.keys).sorted().filter { before[$0] != after[$0] }
            .map { AgentOwnEdit(name: $0, from: before[$0], to: after[$0]) }
        return copy
    }
}

extension AgentOwnEdit {
    init(name: String, from old: String?, to contents: String?) {
        self.init(name: name, replacedHash: old.map(FileHashes.hash), hash: contents.map(FileHashes.hash))
    }
}

extension AgentThread {
    /// Takes the agent's own changes into the hashes the user's are measured from. The other files keep theirs, so an
    /// edit the user made during the request still shows. Without hashes to compare with there is nothing to update.
    ///
    /// A write over text that isn't the baseline's went over an edit of the user's the model hasn't been told of. That
    /// file keeps its hash too, through the agent's later writes, until a message reports it. A deletion always counts as
    /// the agent's: there is no file left to look at.
    mutating func recordOwnEdits(_ edits: [AgentOwnEdit]) {
        for edit in edits {
            let isTest = edit.name.hasPrefix(ProjectLayout.testsFolder + "/")
            let known = (isTest ? testBaselineHashes : baselineHashes)?[edit.name]
            let coversUserEdit = edit.hash != nil && edit.replacedHash != nil && edit.replacedHash != known
            guard !coversUserEdit else { continue }
            if isTest { testBaselineHashes?[edit.name] = edit.hash } else { baselineHashes?[edit.name] = edit.hash }
        }
    }
}
