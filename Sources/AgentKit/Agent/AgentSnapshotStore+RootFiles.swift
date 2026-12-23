import Foundation

/// A checkpoint's copy of the app's root files (`ProjectStore.rootFiles`). It records which names it covers, so a restore
/// can tell "wasn't there" (remove it) from "wasn't looked at" (leave it): a checkpoint taken before a name was enabled,
/// or before root files existed, changes nothing under that name. The size caps limit the agent's tools, not this: every
/// file is kept byte for byte.
extension AgentSnapshotStore {
    static let rootRecordName = "root-files.json"
    static let rootFolderName = "RootFiles"

    private struct RootRecord: Codable {
        let covered: [String]
        let present: [String]
    }

    /// One covered root file as a checkpoint holds it; nil `data` means there was none.
    struct RootState: Equatable {
        let name: String
        let data: Data?
    }

    /// Writes the root files into a checkpoint's `folder`. A store without root files writes nothing. A link, a folder or
    /// a differently spelled file at a name isn't covered, so a restore leaves it as it is.
    func keepRootFiles(in folder: URL) throws {
        guard !store.rootFiles.isEmpty else { return }
        let project = store.directory(projectID)
        let copies = folder.appendingPathComponent(Self.rootFolderName)
        var covered: [String] = [], present: [String] = []
        for file in store.rootFiles {
            let entry = try RootFileEntry.at(file.name, in: project)
            guard entry != .blocked else { continue }
            covered.append(file.name)
            guard entry == .file else { continue }
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            try Self.clone(project.appendingPathComponent(file.name), to: copies.appendingPathComponent(file.name))
            present.append(file.name)
        }
        try JSONEncoder().encode(RootRecord(covered: covered, present: present))
            .write(to: folder.appendingPathComponent(Self.rootRecordName))
    }

    /// What `folder` holds for the root files this store enables; empty when it covers none. Only the store's own names are
    /// taken from the record, so it can't reach any other file.
    func rootStates(in folder: URL) throws -> [RootState] {
        guard let data = try Self.optionalFile(folder.appendingPathComponent(Self.rootRecordName)) else { return [] }
        let record = try Self.reading(Self.rootRecordName) { try JSONDecoder().decode(RootRecord.self, from: data) }
        return try store.rootFiles.map(\.name).filter(record.covered.contains).map { name in
            guard record.present.contains(name) else { return RootState(name: name, data: nil) }
            let copy = folder.appendingPathComponent(Self.rootFolderName).appendingPathComponent(name)
            guard Self.isRegularFile(copy) else { throw AgentSnapshotError.corrupt("\(name) is missing") }
            return RootState(name: name, data: try Self.reading(name) { try Data(contentsOf: copy) })
        }
    }

    /// Throws when a folder sits where a restore has to write, so it stops before anything changes.
    func checkRootDestinations(_ states: [RootState]) throws {
        for state in states where state.data != nil {
            let target = store.directory(projectID).appendingPathComponent(state.name)
            if Self.fileType(target) == .typeDirectory { throw RootFileError.notPlainFile(state.name) }
        }
    }

    func restoreRootFiles(_ states: [RootState]) throws {
        let project = store.directory(projectID)
        for state in states {
            let target = project.appendingPathComponent(state.name)
            if let data = state.data {
                // Written beside it and renamed over, so a link there is replaced and never written through.
                let temp = project.appendingPathComponent(".root-\(UUID().uuidString).tmp")
                defer { try? FileManager.default.removeItem(at: temp) }
                try data.write(to: temp)
                guard rename(temp.path, target.path) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            } else if try FileManager.default.contentsOfDirectory(atPath: project.path).contains(state.name),
                      Self.fileType(target) != .typeDirectory {
                // Listed under exactly this name, so a differently spelled file is never the one removed.
                try FileManager.default.removeItem(at: target)
            }
        }
    }

    /// How many of the covered root files differ between the project now and `states`.
    func rootDifferences(_ states: [RootState]) throws -> Int {
        let project = store.directory(projectID)
        return try states.filter { state in
            let isThere = try RootFileEntry.at(state.name, in: project) == .file
            let now = isThere ? try Data(contentsOf: project.appendingPathComponent(state.name)) : nil
            return now != state.data
        }.count
    }

    /// Whether every root file a folder made by `write(to:)` recorded is still in it.
    static func hasRecordedRootFiles(_ folder: URL) -> Bool {
        let url = folder.appendingPathComponent(rootRecordName)
        guard fileType(url) != nil else { return true }
        guard let data = try? Data(contentsOf: url), let record = try? JSONDecoder().decode(RootRecord.self, from: data) else {
            return false
        }
        let copies = folder.appendingPathComponent(rootFolderName)
        return record.present.allSatisfy { RootFile.isValidName($0) && isRegularFile(copies.appendingPathComponent($0)) }
    }

    /// The type of the entry itself (a link is not followed), or nil when there is none.
    private static func fileType(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private static func isRegularFile(_ url: URL) -> Bool { fileType(url) == .typeRegular }
}
