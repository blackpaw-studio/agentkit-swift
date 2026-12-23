import Foundation

/// The file tools on the app's root files (`ProjectStore.rootFiles`).
extension ProjectToolExecutor {
    /// The root file a read or a delete of `name` means: an enabled one that is there, or that no asset of exactly that
    /// name stands in for. A project may have had such an asset before the app enabled the name.
    func rootTarget(_ name: String) throws -> RootFile? {
        guard let file = store.rootFile(named: name) else { return nil }
        let entry = try RootFileEntry.at(file.name, in: store.directory(projectID))
        return entry != .absent || !assets.list().contains { $0.name == name } ? file : nil
    }

    func readRoot(_ file: RootFile) throws -> ToolOutcome {
        guard let text = try editableText(file) else { return missing(file.name) }
        return ToolOutcome(text: text, isError: false)
    }

    func writeRoot(_ file: RootFile, contents: String) throws -> ToolOutcome {
        guard file.isAgentEditable else { throw RootFileError.notEditable(file.name) }
        // What can't be read as text (too large, binary) is counted as not there; the write still replaces it.
        let old = store.rootFileText(file.name, in: projectID)
        let data = Data(contents.utf8)
        try store.writeRootFile(file.name, data: data, in: projectID)
        return ToolOutcome(text: "Wrote \(file.name) (\(data.count) bytes).", isError: false,
                           effect: .wroteFile(name: file.name, bytes: data.count,
                                              change: LineDiff.compute(old: old, new: contents))).changing(file.name, from: old, to: contents)
    }

    func editRoot(_ file: RootFile, edits: [FileEdit]) throws -> ToolOutcome {
        guard let text = try editableText(file) else {
            return ToolOutcome(text: "\(file.name) doesn't exist; use write_file to create it.", isError: true)
        }
        switch FileEdits.apply(edits, to: text) {
        case .failure(let error): return ToolOutcome(text: error.message + " \(file.name) is unchanged.", isError: true)
        case .success(let edited): return try writeRoot(file, contents: edited)
        }
    }

    func deleteRoot(_ file: RootFile) throws -> ToolOutcome {
        guard file.isAgentEditable else { throw RootFileError.notEditable(file.name) }
        try store.deleteRootFile(file.name, in: projectID)
        return ToolOutcome(text: "Deleted \(file.name).", isError: false, effect: .deletedFile(name: file.name)).changing(file.name, from: nil, to: nil)
    }

    /// Runs a tool the host does the work of, which may rewrite a root file (one that lists the packages, say): what
    /// differs afterwards is the agent's change.
    func trackingRootFiles(_ tool: () async -> ToolOutcome) async -> ToolOutcome {
        let before = rootTexts()
        return await tool().changing(from: before, to: rootTexts())
    }

    private func rootTexts() -> [String: String] {
        Dictionary(uniqueKeysWithValues: rootGrepSources().map { ($0.name, $0.text) })
    }

    /// The file's text for the agent; nil when there is no file.
    private func editableText(_ file: RootFile) throws -> String? {
        guard file.isAgentEditable else { throw RootFileError.notEditable(file.name) }
        guard let data = try store.readRootFile(file.name, in: projectID) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else { throw RootFileError.notText(file.name) }
        return text
    }

    /// `list_files`' section for the root files; nil for a store without any.
    func rootFileListing() throws -> String? {
        guard !store.rootFiles.isEmpty else { return nil }
        let directory = store.directory(projectID)
        let lines = try store.existingRootFiles(in: projectID).map { file in
            let size = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(file.name).path)[.size]
            let managed = file.isAgentEditable ? "" : ", managed by the app: not readable or editable"
            return "- \(file.name) (\(AssetSize.label(size as? Int ?? 0))\(managed))"
        }
        return lines.isEmpty ? "Root files: (none)" : "Root files:\n" + lines.joined(separator: "\n")
    }

    /// The editable root files a search covers; one that can't be read as text is left out.
    func rootGrepSources() -> [GrepSource] {
        store.rootFiles.filter(\.isAgentEditable).compactMap { file in
            store.rootFileText(file.name, in: projectID).map { GrepSource(name: file.name, text: $0) }
        }
    }

    /// Why a search of one root file can't run, so the agent isn't just told the file doesn't exist.
    func checkRootSearch(_ name: String?) throws {
        guard let name, let file = try rootTarget(name), try store.existingRootFiles(in: projectID).contains(file) else { return }
        _ = try editableText(file)
    }
}
