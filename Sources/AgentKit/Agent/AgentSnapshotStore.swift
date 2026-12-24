import Foundation

public enum AgentSnapshotError: Error, Equatable, Sendable {
    case nothingToUndo
    case corrupt(String)
    case notFound(Int)
    /// Only manual checkpoints are deleted by hand; the others age out.
    case notDeletable(Int)
    /// Undo would restore an agent checkpoint taken before an import replaced the project, mixing the two; restoring
    /// the "Before import" checkpoint is the way back.
    case undoCrossesImport(beforeImportID: Int)
}

/// A project's checkpoints. Agent ones belong to a chat and live with it, under `agent/snapshots/<n>/`: a new chat or an
/// opened old one swaps them. Manual and before-restore ones belong to the project, under `agent/checkpoints/<n>/`, which
/// no chat operation touches. A checkpoint's id is its folder number for an agent one and `-(number + 1)` for a project
/// one, so ids are unique across both and the sign says which store holds it. Each holds every `fileOrder` source plus `order.json`, a
/// `meta.json` (date, kind, label), a clone of `Assets/`, `Packages.resolved` and, for a store with root files, those
/// (`RootFiles/` and `root-files.json`), plus the project's `Tests/` with `tests.json`. The project's own `.swift` listing never sees them. A directory without `meta.json` predates checkpoints: it counts as an agent checkpoint, holds sources only,
/// and restoring it leaves assets and packages as they are.
public struct AgentSnapshotStore {
    public static let orderFileName = "order.json"
    public static let metaFileName = "meta.json"
    /// Present only in a checkpoint that covers settings: the project's `build`, `allowedDomains`, `origin` and `assetOrder`. Such a checkpoint
    /// also holds the agent notes when there were any, and restoring it removes notes written since.
    public static let settingsFileName = "settings.json"

    struct Settings: Codable, Equatable {
        let build: BuildSettings
        let allowedDomains: [String]
        let origin: ProjectOrigin?
        /// Nil in checkpoints written before it was kept.
        let assetOrder: [String]?
    }
    static let tempPrefix = ".tmp-"
    /// Agent checkpoints kept, and manual plus before-restore ones kept (one shared cap).
    public static let agentKept = 30
    public static let otherKept = 20

    let store: ProjectStore
    let projectID: UUID
    private let now: () -> Date
    /// Test seam: runs once a restore has replaced the sources and before it touches anything else, so a test can
    /// leave a restore half done. Nil in production. Public so an app's own crash tests can stop a restore there.
    public var afterSourcesApplied: (@Sendable () throws -> Void)?

    public init(store: ProjectStore, projectID: UUID, now: @escaping () -> Date = Date.init) {
        self.store = store; self.projectID = projectID; self.now = now
    }

    /// The chat's agent checkpoints.
    private var root: URL { store.directory(projectID).appendingPathComponent("agent/snapshots") }
    /// The project's manual and before-restore checkpoints, kept across chats.
    private var projectRoot: URL { store.directory(projectID).appendingPathComponent("agent/checkpoints") }
    private static func isProjectLevel(_ id: Int) -> Bool { id < 0 }
    private static func projectID(number: Int) -> Int { -(number + 1) }
    private func root(for id: Int) -> URL { Self.isProjectLevel(id) ? projectRoot : root }
    private func folderName(_ id: Int) -> String { String(Self.isProjectLevel(id) ? -(id + 1) : id) }
    private func directory(_ id: Int) -> URL { root(for: id).appendingPathComponent(folderName(id)) }
    /// The project's folder, where its `Packages.resolved` is.
    public var projectDirectory: URL { store.directory(projectID) }
    private var assetsDirectory: URL { store.assetStore(for: projectID).directory }
    private var packagesFile: URL { projectDirectory.appendingPathComponent(PackagesResolved.fileName) }
    private var notesFile: URL { projectDirectory.appendingPathComponent("agent").appendingPathComponent(ProjectNotes.fileName) }

    // MARK: Listing

    /// The chat's agent checkpoint numbers on disk, ascending. Project-level ones are not the chat's: they never make a
    /// chat non-empty. Temp directories and anything non-numeric are ignored.
    public func available() -> [Int] { Self.numbers(in: root) }

    private static func numbers(in directory: URL) -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { Int($0) }.filter { $0 >= 0 }.sorted()
    }

    /// The chat's newest agent checkpoint number.
    public func latest() -> Int? { available().last }

    /// The newest agent checkpoint: what Undo restores.
    public func latestAgent() -> Int? { latest() }

    /// Every checkpoint the project has: the chat's agent ones and all project-level ones, newest first.
    public func list() -> [Checkpoint] {
        let project = Self.numbers(in: projectRoot).reversed().map { Self.projectID(number: $0) }
        let agent = available().reversed()
        let all = (project + agent).enumerated().map { (order: $0.offset, checkpoint: Checkpoint(id: $0.element, meta: meta(of: $0.element))) }
        return all.sorted { lhs, rhs in
            lhs.checkpoint.meta.date != rhs.checkpoint.meta.date ? lhs.checkpoint.meta.date > rhs.checkpoint.meta.date : lhs.order < rhs.order
        }.map(\.checkpoint)
    }

    private func exists(_ id: Int) -> Bool { FileManager.default.fileExists(atPath: directory(id).path) }

    private func meta(of n: Int) -> CheckpointMeta {  // `n` is an id
        let dir = directory(n)
        if let data = try? Data(contentsOf: dir.appendingPathComponent(Self.metaFileName)),
           let meta = try? Self.decoder.decode(CheckpointMeta.self, from: data) { return meta }
        let modified = (try? FileManager.default.attributesOfItem(atPath: dir.path))?[.modificationDate] as? Date
        return CheckpointMeta(date: modified ?? .distantPast, kind: .agent, label: "")
    }

    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    // MARK: Folders made elsewhere

    /// The files of a folder holding exactly `sources`, in that order, with `build` and default other settings, for a caller
    /// that writes them itself and then restores the folder with `restoreExactly(from:)`. It covers no root files and no
    /// `Tests/`, so restoring it leaves them as they are.
    public static func folderFiles(sources: [(name: String, data: Data)], build: BuildSettings,
                                   date: Date) throws -> [(name: String, data: Data)] {
        let settings = Settings(build: build, allowedDomains: [], origin: nil, assetOrder: [])
        return try sources + [
            (orderFileName, JSONEncoder().encode(sources.map(\.name))),
            (settingsFileName, JSONEncoder().encode(settings)),
            (metaFileName, encoder.encode(CheckpointMeta(date: date, kind: .agent, label: ""))),
        ]
    }

    /// The source names a folder's `orderFileName` lists, or nil when it can't be read.
    public static func sourceNames(decoding order: Data) -> [String]? { try? JSONDecoder().decode([String].self, from: order) }

    /// The build settings a folder's `settingsFileName` holds, or nil when it can't be read.
    public static func buildSettings(decoding settings: Data) -> BuildSettings? {
        (try? JSONDecoder().decode(Settings.self, from: settings))?.build
    }

    // MARK: Taking

    /// Writes to a temp directory and renames it into place, so a crash never leaves half a checkpoint. Refuses a project
    /// whose `Assets/` or `Tests/` holds a symbolic link or anything but plain files and folders.
    ///
    /// `n` is the chat's checkpoint number for an agent checkpoint and a project-level folder number for the others;
    /// either way the result is addressed by `id` (see the type's note). `includesSettings` also keeps the agent notes,
    /// `build` and `allowedDomains`, for a checkpoint taken before something replaces them (an import).
    @discardableResult
    public func take(n: Int, kind: CheckpointKind = .agent, label: String = "", includesSettings: Bool = false) throws -> Int {
        let fm = FileManager.default
        let id = kind == .agent ? n : Self.projectID(number: n)
        let root = root(for: id)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        removeTempDirectories()
        let project = try store.load(projectID)
        let temp = root.appendingPathComponent("\(Self.tempPrefix)\(n)")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        do {
            try fill(temp, from: project, kind: kind, label: label, includesSettings: includesSettings)
            try? fm.removeItem(at: directory(id))
            try fm.moveItem(at: temp, to: directory(id))
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
        return id
    }

    /// Writes everything a checkpoint holds into `folder`, which exists and is empty. `meta.json` comes last.
    private func fill(_ folder: URL, from project: Project, kind: CheckpointKind, label: String, includesSettings: Bool) throws {
        let fm = FileManager.default
        for name in project.fileOrder {
            try Data(store.read(file: name, in: projectID).utf8).write(to: folder.appendingPathComponent(name))
        }
        try JSONEncoder().encode(project.fileOrder).write(to: folder.appendingPathComponent(Self.orderFileName))
        try cloneAssets(to: folder.appendingPathComponent(ProjectAssetStore.folderName))
        try keepRootFiles(in: folder)
        try keepTests(in: folder)
        if fm.fileExists(atPath: packagesFile.path) {
            try Self.clone(packagesFile, to: folder.appendingPathComponent(PackagesResolved.fileName))
        }
        if includesSettings {
            let settings = Settings(build: project.build, allowedDomains: project.allowedDomains, origin: project.origin, assetOrder: project.assetOrder)
            try JSONEncoder().encode(settings).write(to: folder.appendingPathComponent(Self.settingsFileName))
            if fm.fileExists(atPath: notesFile.path) {
                try Self.clone(notesFile, to: folder.appendingPathComponent(ProjectNotes.fileName))
            }
        }
        let meta = CheckpointMeta(date: now(), kind: kind, label: Checkpoint.clean(label))
        try Self.encoder.encode(meta).write(to: folder.appendingPathComponent(Self.metaFileName))
    }

    /// Writes a checkpoint of the whole project, settings and notes included, to a new folder that isn't one of the
    /// project's checkpoints: the version history keeps its own. Fails when `folder` exists. A failure leaves nothing.
    public func write(to folder: URL) throws {
        let fm = FileManager.default
        let project = try store.load(projectID)
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        do { try fill(folder, from: project, kind: .agent, label: "", includesSettings: true) } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    /// Takes a checkpoint under the next free number of its store and returns its id.
    @discardableResult
    public func takeNext(kind: CheckpointKind, label: String, includesSettings: Bool = false) throws -> Int {
        let numbers = kind == .agent ? available() : Self.numbers(in: projectRoot)
        let (next, overflow) = (numbers.last ?? -1).addingReportingOverflow(1)
        guard !overflow else { throw AgentSnapshotError.corrupt("checkpoint numbering can't advance") }
        return try take(n: next, kind: kind, label: label, includesSettings: includesSettings)
    }

    // MARK: End state

    /// The sources of a checkpoint: file order and text.
    public struct Sources: Equatable, Sendable {
        public let order: [String]
        public let files: [String: String]
    }

    static let endFolderName = ".end"

    /// Saves the project's sources as they are now, next to checkpoint `id`'s own, as the state the request that took it
    /// left behind. Sources only, no assets. A second call replaces the first. It lives in the checkpoint's folder, so
    /// undo and pruning remove it with the start; restoring and `diffCount` never read it.
    public func recordEnd(id: Int) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory(id).path) else { throw AgentSnapshotError.notFound(id) }
        let project = try store.load(projectID)
        let temp = directory(id).appendingPathComponent("\(Self.tempPrefix)end")
        try? fm.removeItem(at: temp)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        do {
            for name in project.fileOrder { try Data(store.read(file: name, in: projectID).utf8).write(to: temp.appendingPathComponent(name)) }
            try JSONEncoder().encode(project.fileOrder).write(to: temp.appendingPathComponent(Self.orderFileName))
            let end = directory(id).appendingPathComponent(Self.endFolderName)
            try? fm.removeItem(at: end)
            try fm.moveItem(at: temp, to: end)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    /// The project's sources when checkpoint `id` was taken; nil when it is gone.
    public func sources(id: Int) throws -> Sources? { try readSources(in: directory(id)) }

    /// Whether checkpoint `id` has an end state saved; a file check, cheap enough for a view to ask.
    public func hasEnd(id: Int) -> Bool {
        FileManager.default.fileExists(atPath: directory(id).appendingPathComponent(Self.endFolderName).appendingPathComponent(Self.orderFileName).path)
    }

    /// The project's sources when the request that took checkpoint `id` finished; nil when none were recorded.
    public func endSources(id: Int) throws -> Sources? { try readSources(in: directory(id).appendingPathComponent(Self.endFolderName)) }

    private func readSources(in dir: URL) throws -> Sources? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(Self.orderFileName)) else { return nil }
        let order: [String]
        do { order = try JSONDecoder().decode([String].self, from: data) } catch { throw AgentSnapshotError.corrupt("order.json: \(error.message(for: .model))") }
        var files: [String: String] = [:]
        var earlier = CaseInsensitiveNames()
        for name in order {
            try store.checkFileName(name, addingTo: &earlier)
            files[name] = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
        }
        return Sources(order: order, files: files)
    }

    // MARK: Restoring

    /// Undo: restores the newest agent checkpoint, then removes it. No before-restore checkpoint is taken, so files the
    /// agent can't change stay as they are now: root files that aren't `isAgentEditable`, and anything in `Tests/` but
    /// `Tests/<name>.swift`. One of those sources that is gone comes back when this removes a source the checkpoint doesn't
    /// list: that may be the same file under a new name. Returns the file order it leaves.
    @discardableResult
    public func restoreLatest() throws -> [String] { try restoreLatest(policy: .default).order }

    /// What an Undo left.
    struct Undone {
        let order: [String]
        /// Whether it left the source, test or root file of this name as the user has it. True of a missing one too.
        let leftAlone: (String) -> Bool
    }

    /// `restoreLatest()` for an agent under `policy`: the sources, root files and tests it makes read-only stay too. It is
    /// the policy of now, since a checkpoint doesn't say which one it was taken under.
    @discardableResult
    func restoreLatest(policy: ToolPolicy) throws -> Undone {
        guard let n = latestAgent() else { throw AgentSnapshotError.nothingToUndo }
        if let barrier = newestSettingsCheckpoint(), meta(of: n).date < barrier.date {
            throw AgentSnapshotError.undoCrossesImport(beforeImportID: barrier.id)
        }
        let prepared = try prepare(n, undoPolicy: policy)
        let order = try apply(prepared)
        try FileManager.default.removeItem(at: directory(n))
        let broughtBack = Set(prepared.lostSources.map(\.name))
        return Undone(order: order) { [store] name in
            guard store.rootFile(named: name) == nil else { return !policy.allowsChanges(to: name) }
            return prepared.keepsSource(name) && !broughtBack.contains(name)
        }
    }

    /// The newest project-level checkpoint that covers settings (taken before an import replaced the project).
    private func newestSettingsCheckpoint() -> (id: Int, date: Date)? {
        Self.numbers(in: projectRoot).map { Self.projectID(number: $0) }
            .filter { FileManager.default.fileExists(atPath: directory($0).appendingPathComponent(Self.settingsFileName).path) }
            .map { (id: $0, date: meta(of: $0).date) }
            .max { $0.date < $1.date }
    }

    /// Restores checkpoint `id` and removes it, taking no before-restore checkpoint: the rollback of a failed import,
    /// which must not need disk space for another copy.
    public func rollBack(to id: Int) throws {
        guard exists(id) else { throw AgentSnapshotError.notFound(id) }
        try apply(try prepare(id))
        try FileManager.default.removeItem(at: directory(id))
    }

    /// Restores any checkpoint and keeps it. A before-restore checkpoint is taken first, so the restore can be undone;
    /// the checkpoint is read and validated before anything is touched.
    public func restore(id: Int) throws -> RestoreResult {
        guard exists(id) else { throw AgentSnapshotError.notFound(id) }
        let prepared = try prepare(id)
        let before: Int
        do {
            before = try takeNext(kind: .beforeRestore, label: Checkpoint.restoreLabel(prepared.modelTitle),
                                  includesSettings: prepared.settings != nil)
        } catch {
            prepared.discardStaging()
            throw error
        }
        try apply(prepared)
        try prune(protecting: [id, before])
        return RestoreResult(label: prepared.title, modelLabel: prepared.modelTitle, order: prepared.order,
                             beforeRestoreID: before)
    }

    /// Puts the project back exactly as checkpoint `id` held it (sources and their order, assets, tests, packages and, for a
    /// checkpoint that covers settings, notes and settings) and keeps the checkpoint. Unlike `restore(id:)` it takes no
    /// before-restore checkpoint, so running it again after an interruption gives the same result and costs no space.
    /// The checkpoint is read and validated before anything is touched. Returns the restored file order.
    @discardableResult
    public func restoreExactly(id: Int) throws -> [String] {
        try requireExists(id)
        let prepared = try prepare(id)
        try apply(prepared)
        return prepared.order
    }

    /// Whether a folder made by `write(to:)` still has every part a restore can't do without. It looks, but reads only the
    /// file order.
    public static func isComplete(_ folder: URL) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(orderFileName)),
              let order = try? JSONDecoder().decode([String].self, from: data) else { return false }
        return ([metaFileName, settingsFileName] + order).allSatisfy {
            (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path))?[.type] as? FileAttributeType == .typeRegular
        } && hasRecordedRootFiles(folder) && hasRecordedTests(folder)
    }

    /// `restoreExactly(id:)` for a folder made by `write(to:)`. Such a folder always has its `meta.json` and settings, so
    /// one without them is damaged and nothing is restored.
    @discardableResult
    public func restoreExactly(from folder: URL) throws -> [String] {
        for name in [Self.metaFileName, Self.settingsFileName]
        where !FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            throw AgentSnapshotError.corrupt("\(name) is missing")
        }
        let prepared = try prepare(in: folder, title: "")
        try apply(prepared)
        return prepared.order
    }

    /// Whether what a build is made from differs from checkpoint `id`'s: the sources (files, their order and their text),
    /// and, when the checkpoint recorded them, the assets, `Packages.resolved` and the build settings. Notes and
    /// `Tests/` aren't compared: they never reach the app's build.
    public func sourcesChanged(since id: Int) throws -> Bool {
        guard exists(id) else { throw AgentSnapshotError.notFound(id) }
        return try sourcesChanged(since: directory(id))
    }

    /// `sourcesChanged(since:)` for a folder made by `write(to:)`.
    public func sourcesChanged(since folder: URL) throws -> Bool {
        guard let then = try readSources(in: folder) else { throw AgentSnapshotError.corrupt("order.json is missing") }
        let order = try store.load(projectID).fileOrder
        guard order == then.order else { return true }
        for name in order where try store.read(file: name, in: projectID) != then.files[name] { return true }
        return try nonSourceInputsChanged(since: folder)
    }

    /// The part of a build's input that isn't Swift: assets, root files, packages and build settings. A checkpoint older than the ones
    /// that recorded them (no `meta.json`) holds sources only, so nothing else can be said to differ; one without
    /// `settings.json` says nothing about the build settings.
    private func nonSourceInputsChanged(since folder: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.metaFileName).path) else { return false }
        if Self.differences(between: assetsDirectory, and: folder.appendingPathComponent(ProjectAssetStore.folderName), as: .assets) > 0 { return true }
        if Self.filesDiffer(packagesFile, folder.appendingPathComponent(PackagesResolved.fileName)) { return true }
        if try rootDifferences(rootStates(in: folder)) > 0 { return true }
        guard let data = try Self.optionalFile(folder.appendingPathComponent(Self.settingsFileName)) else { return false }
        let then = try Self.reading(Self.settingsFileName) { try JSONDecoder().decode(Settings.self, from: data) }
        return try store.load(projectID).build != then.build
    }

    /// The source files of a folder made by `write(to:)`, by name; nil when it has no file order.
    public func sourceFiles(in folder: URL) throws -> [String: String]? { try readSources(in: folder)?.files }

    /// The text of the project's source files now, in file order. A file that can't be read is left out.
    public func currentSourceTexts() -> [String] {
        ((try? store.load(projectID).fileOrder) ?? []).compactMap { try? store.read(file: $0, in: projectID) }
    }

    /// The packages pinned in `directory`; none when it has no readable `Packages.resolved`.
    public static func pins(in directory: URL) -> PackagesResolved { (try? PackagesResolved.load(from: directory)) ?? PackagesResolved() }

    /// How many files differ between the project now and checkpoint `id`: sources, assets, tests, root files and
    /// `Packages.resolved` that are changed, added or removed since.
    public func diffCount(id: Int) throws -> Int {
        guard exists(id) else { throw AgentSnapshotError.notFound(id) }
        let prepared = try prepare(id, stagingAssets: false)
        let dir = directory(id)
        let current = try store.load(projectID).fileOrder
        var differing = 0
        let currentNames = Set(current)
        let kept = Dictionary(prepared.sources.map { ($0.name, $0.contents) }, uniquingKeysWith: { first, _ in first })
        for name in currentNames.union(prepared.order) {
            let now = currentNames.contains(name) ? try? store.read(file: name, in: projectID) : nil
            let then = kept[name]
            if now != then { differing += 1 }
        }
        guard prepared.isFull else { return differing }
        differing += Self.differences(between: assetsDirectory, and: dir.appendingPathComponent(ProjectAssetStore.folderName), as: .assets)
        differing += try testsDifferences(from: dir)
        let thenPackages = dir.appendingPathComponent(PackagesResolved.fileName)
        differing += Self.filesDiffer(packagesFile, thenPackages) ? 1 : 0
        differing += try rootDifferences(prepared.rootFiles)
        if let settings = prepared.settings {
            let project = try store.load(projectID)
            differing += Settings(build: project.build, allowedDomains: project.allowedDomains, origin: project.origin, assetOrder: project.assetOrder) == settings ? 0 : 1
            differing += Self.filesDiffer(notesFile, dir.appendingPathComponent(ProjectNotes.fileName)) ? 1 : 0
        }
        return differing
    }

    private struct Prepared {
        let title: String
        var modelTitle = ""
        let order: [String]
        let sources: [(name: String, contents: String)]
        /// The project's sources a restore neither writes nor removes, by name: for Undo, the ones the agent can't change.
        var keepsSource: (String) -> Bool = { _ in false }
        /// Sources `keepsSource` picks that are gone and come back all the same; see `lostSources(from:order:keeping:)`.
        var lostSources: [(name: String, contents: Data)] = []
        /// Written by a build that records assets and packages; older checkpoints hold sources only.
        let isFull: Bool
        let stagedAssets: URL?
        let packages: Data?
        /// Set only for a checkpoint that covers settings; `notes` is then nil when there were none.
        var settings: Settings? = nil
        var notes: Data? = nil
        var rootFiles: [RootState] = []
        var tests: TestsRestore = .leave

        /// Removes staged folders that weren't swapped in.
        func discardStaging() {
            for staged in [stagedAssets, tests.staged].compactMap({ $0 }) { try? FileManager.default.removeItem(at: staged) }
        }
    }

    /// Reads and validates everything a restore will write. Nothing in the project changes. With `undoPolicy` (Undo) it
    /// leaves out the sources, root files and tests an agent under that policy can't change.
    private func prepare(_ n: Int, stagingAssets: Bool = true, undoPolicy: ToolPolicy? = nil) throws -> Prepared {
        let checkpoint = Checkpoint(id: n, meta: meta(of: n))
        var prepared = try prepare(in: directory(n), title: checkpoint.title, stagingAssets: stagingAssets, undoPolicy: undoPolicy)
        prepared.modelTitle = checkpoint.title(for: .model)
        return prepared
    }

    private func prepare(in dir: URL, title: String, stagingAssets: Bool = true, undoPolicy: ToolPolicy? = nil) throws -> Prepared {
        let order = try Self.reading(Self.orderFileName) {
            try JSONDecoder().decode([String].self, from: Data(contentsOf: dir.appendingPathComponent(Self.orderFileName)))
        }
        let keepsSource = sourcesUndoKeeps(undoPolicy, order: order)
        var sources: [(name: String, contents: String)] = []
        var earlier = CaseInsensitiveNames()
        for name in order {
            try Self.reading("sources") {
                try store.checkFileName(name, addingTo: &earlier)
                guard !keepsSource(name) else { return }
                let data = try Data(contentsOf: dir.appendingPathComponent(name))
                guard let contents = String(data: data, encoding: .utf8) else { throw AgentSnapshotError.corrupt("\(name) isn't UTF-8") }
                sources.append((name, contents))
            }
        }
        let lostSources = try lostSources(from: dir, order: order, keeping: keepsSource)
        let isFull = FileManager.default.fileExists(atPath: dir.appendingPathComponent(Self.metaFileName).path)
        guard isFull else {
            return Prepared(title: title, order: order, sources: sources, keepsSource: keepsSource, lostSources: lostSources,
                            isFull: false, stagedAssets: nil, packages: nil)
        }
        let packages = try Self.optionalFile(dir.appendingPathComponent(PackagesResolved.fileName))
        let settings = try Self.reading(Self.settingsFileName) {
            try Self.optionalFile(dir.appendingPathComponent(Self.settingsFileName)).map { try JSONDecoder().decode(Settings.self, from: $0) }
        }
        let notes = settings == nil ? nil : try Self.optionalFile(dir.appendingPathComponent(ProjectNotes.fileName))
        let rootFiles = try rootStates(in: dir).filter { state in
            guard let undoPolicy else { return true }
            return store.rootFile(named: state.name)?.isAgentEditable == true && undoPolicy.allowsChanges(to: state.name)
        }
        if stagingAssets { try checkRootDestinations(rootFiles) }
        let staged = stagingAssets ? try stageAssets(from: dir.appendingPathComponent(ProjectAssetStore.folderName)) : nil
        let tests: TestsRestore
        do { tests = stagingAssets ? try stageTests(from: dir, undoPolicy: undoPolicy) : .leave } catch {
            if let staged { try? FileManager.default.removeItem(at: staged) }
            throw error
        }
        return Prepared(title: title, order: order, sources: sources, keepsSource: keepsSource, lostSources: lostSources,
                        isFull: true, stagedAssets: staged, packages: packages, settings: settings, notes: notes,
                        rootFiles: rootFiles, tests: tests)
    }

    /// Picks the sources an Undo under `policy` leaves alone, of a checkpoint that lists `order`: the ones the agent can't
    /// change, and a file with such a name in another case, which is that file renamed. None without a policy.
    private func sourcesUndoKeeps(_ policy: ToolPolicy?, order: [String]) -> (String) -> Bool {
        guard let policy else { return { _ in false } }
        let isProtected: (String) -> Bool = { [store] in (try? store.projectPath($0)) == nil || !policy.allowsChanges(to: $0) }
        let listed = CaseInsensitiveNames(order.filter(isProtected))
        return { isProtected($0) || listed.firstMatch($0) != nil }
    }

    /// The sources in `folder` that Undo leaves alone, are gone from the project and yet have to come back. The user may
    /// have given one a name the agent can change, and Undo removes that file, since the checkpoint doesn't list it. Nothing
    /// tells it from a new file, so any such removal brings them all back. Without one, a file the user deleted stays deleted.
    private func lostSources(from folder: URL, order: [String], keeping isKept: (String) -> Bool) throws -> [(name: String, contents: Data)] {
        let protected = order.filter(isKept)
        guard !protected.isEmpty else { return [] }
        let existing = try store.load(projectID).fileOrder
        let there = CaseInsensitiveNames(existing), listed = CaseInsensitiveNames(order)
        guard existing.contains(where: { !isKept($0) && listed.firstMatch($0) == nil }) else { return [] }
        return try protected.filter { there.firstMatch($0) == nil }.map { name in
            (name, try Self.reading("sources") { try Data(contentsOf: folder.appendingPathComponent(name)) })
        }
    }

    /// Runs one step of reading a checkpoint. Only what says the checkpoint itself is damaged (a missing file, text or JSON
    /// that doesn't decode, a bad name) becomes `corrupt`. Any other read error may pass, so it is rethrown as it is and the
    /// caller can try again later.
    static func reading<T>(_ what: String, _ step: () throws -> T) throws -> T {
        do { return try step() } catch where isDamage(error) { throw AgentSnapshotError.corrupt("\(what): \(error.message(for: .model))") }
    }

    private static func isDamage(_ error: any Error) -> Bool { error is DecodingError || error is ProjectStoreError || isMissingFile(error) }

    private static func isMissingFile(_ error: any Error) -> Bool {
        let code = (error as? CocoaError)?.code
        return code == .fileReadNoSuchFile || code == .fileNoSuchFile
    }

    /// The file's bytes, or nil when there is no such file.
    static func optionalFile(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) } catch where isMissingFile(error) { return nil }
    }

    /// Throws `notFound` only when checkpoint `id` is really absent, and the read error when it can't be looked up.
    private func requireExists(_ id: Int) throws {
        do { _ = try FileManager.default.attributesOfItem(atPath: directory(id).path) } catch where Self.isMissingFile(error) {
            throw AgentSnapshotError.notFound(id)
        }
    }

    /// Returns the file order it leaves.
    @discardableResult
    private func apply(_ prepared: Prepared) throws -> [String] {
        let fm = FileManager.default
        defer { prepared.discardStaging() }
        let project = try store.replaceSources(of: projectID, with: prepared.sources, order: prepared.order, keeping: prepared.keepsSource,
                                               bringingBack: prepared.lostSources)
        try afterSourcesApplied?()
        guard prepared.isFull else { return project.fileOrder }
        try restoreRootFiles(prepared.rootFiles)
        try restoreTests(prepared.tests)
        try Self.swap(prepared.stagedAssets, into: assetsDirectory)
        if let packages = prepared.packages {
            try packages.write(to: packagesFile, options: .atomic)
        } else if fm.fileExists(atPath: packagesFile.path) {
            try fm.removeItem(at: packagesFile)
        }
        if let settings = prepared.settings {
            if let notes = prepared.notes {
                try fm.createDirectory(at: notesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try notes.write(to: notesFile, options: .atomic)
            } else if fm.fileExists(atPath: notesFile.path) {
                try fm.removeItem(at: notesFile)
            }
            try store.setBuildSettings(projectID, settings.build)
            try store.setAllowedDomains(projectID, settings.allowedDomains)
            try store.setOrigin(projectID, settings.origin)
            if let order = settings.assetOrder { try store.setAssetOrder(projectID, order) }
        }
        return try store.load(projectID).fileOrder  // reconciles assetOrder with the restored folder
    }

    /// Puts `staged` where `directory` is, or removes `directory` when there is nothing staged.
    static func swap(_ staged: URL?, into directory: URL) throws {
        let fm = FileManager.default
        let isThere = fm.fileExists(atPath: directory.path)
        switch (staged, isThere) {
        case (let staged?, true): _ = try fm.replaceItemAt(directory, withItemAt: staged)
        case (let staged?, false): try fm.moveItem(at: staged, to: directory)
        case (nil, true): try fm.removeItem(at: directory)
        case (nil, false): break
        }
    }

    // MARK: Assets

    /// Clones the project's assets into `destination` (not created when there are none). Throws on a link, an odd kind of
    /// entry or a tree deeper than `AssetPath.maxDepth`; the downloads' scratch folder is skipped.
    private func cloneAssets(to destination: URL) throws {
        guard FileManager.default.fileExists(atPath: assetsDirectory.path) else { return }
        let tree = try FolderTree.read(assetsDirectory, as: .assets)
        guard !tree.isEmpty else { return }
        try tree.clone(from: assetsDirectory, to: destination)
    }

    /// A copy of a checkpoint's assets beside the project's folder, ready to swap in; nil when the checkpoint has none.
    /// The swap replaces the whole folder, so anything not in the checkpoint, folders included, goes away.
    private func stageAssets(from source: URL) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return nil }
        let tree = try FolderTree.read(source, as: .assets)
        let staging = assetsDirectory.deletingLastPathComponent().appendingPathComponent("Assets.restore-\(UUID().uuidString)")
        do {
            try tree.clone(from: source, to: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return staging
    }

    /// The files and folders of an `Assets/` or `Tests/` tree by relative path, read without following links.
    struct FolderTree {
        /// Which folder is read, and what is particular to it.
        struct Kind {
            let name: String
            /// A top-level entry that is only scratch space.
            var skipped: String? = nil
            var maxDepth: Int? = nil
            static let assets = Kind(name: ProjectAssetStore.folderName, skipped: ProjectAssetStore.tempFolderName, maxDepth: AssetPath.maxDepth)
            static let tests = Kind(name: ProjectLayout.testsFolder)
        }

        let folders: [String]
        let files: [String]
        var isEmpty: Bool { folders.isEmpty && files.isEmpty }

        /// Throws `corrupt` for a symbolic link, any entry that is neither a regular file nor a folder, or a path deeper than
        /// the kind allows, and rethrows any error listing or inspecting an entry, so an unreadable folder fails the
        /// backup or restore instead of reading as an empty one. Entries are cloned as they are: names are not re-validated,
        /// so a stray file `list()` ignores is still part of the backup.
        static func read(_ root: URL, as kind: Kind) throws -> FolderTree {
            var folders: [String] = [], files: [String] = []
            try walk(root, as: kind, relativeTo: "", folders: &folders, files: &files)
            return FolderTree(folders: folders.sorted(), files: files.sorted())
        }

        private static func walk(_ directory: URL, as kind: Kind, relativeTo prefix: String, folders: inout [String], files: inout [String]) throws {
            let fm = FileManager.default
            for name in try fm.contentsOfDirectory(atPath: directory.path) {
                let relative = prefix.isEmpty ? name : "\(prefix)/\(name)"
                if relative == kind.skipped { continue }
                if let maxDepth = kind.maxDepth, relative.split(separator: "/").count > maxDepth {
                    throw AgentSnapshotError.corrupt("\(relative) in \(kind.name) is nested too deep")
                }
                let url = directory.appendingPathComponent(name)
                switch try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType {
                case .typeDirectory?:
                    folders.append(relative)
                    try walk(url, as: kind, relativeTo: relative, folders: &folders, files: &files)
                case .typeRegular?: files.append(relative)
                default: throw AgentSnapshotError.corrupt("\(relative) in \(kind.name) isn't a plain file or folder")
                }
            }
        }

        /// Creates `destination` with every folder (parents first) and a copy-on-write clone of every file.
        func clone(from source: URL, to destination: URL) throws {
            let fm = FileManager.default
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            for folder in folders { try fm.createDirectory(at: destination.appendingPathComponent(folder), withIntermediateDirectories: true) }
            for file in files {
                try AgentSnapshotStore.clone(source.appendingPathComponent(file), to: destination.appendingPathComponent(file))
            }
        }
    }

    /// Copy-on-write clone, so unchanged files cost no disk; falls back to a copy where the volume can't clone.
    static func clone(_ source: URL, to destination: URL) throws {
        if clonefile(source.path, destination.path, UInt32(CLONE_NOFOLLOW)) == 0 { return }
        guard errno == ENOTSUP || errno == EXDEV else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    private static func filesDiffer(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        switch (fm.fileExists(atPath: a.path), fm.fileExists(atPath: b.path)) {
        case (false, false): return false
        case (true, true): return !fm.contentsEqual(atPath: a.path, andPath: b.path)
        default: return true
        }
    }

    /// Files that differ between two trees: changed, added or removed, at any depth. A folder with no files in it that
    /// exists on one side only counts once, so creating or deleting an empty folder shows as a change.
    static func differences(between a: URL, and b: URL, as kind: FolderTree.Kind) -> Int {
        let left = (try? FolderTree.read(a, as: kind)) ?? FolderTree(folders: [], files: [])
        let right = (try? FolderTree.read(b, as: kind)) ?? FolderTree(folders: [], files: [])
        let files = Set(left.files).union(right.files)
        var differing = files.filter { filesDiffer(a.appendingPathComponent($0), b.appendingPathComponent($0)) }.count
        func isEmpty(_ folder: String, in tree: FolderTree) -> Bool { !tree.files.contains { $0.hasPrefix(folder + "/") } }
        let onlyLeft = Set(left.folders).subtracting(right.folders).filter { isEmpty($0, in: left) }
        let onlyRight = Set(right.folders).subtracting(left.folders).filter { isEmpty($0, in: right) }
        differing += onlyLeft.count + onlyRight.count
        return differing
    }

    // MARK: Removing

    /// Removes one checkpoint; an absent one is not an error.
    public func remove(n: Int) throws {  // `n` is an id
        let dir = directory(n)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        try FileManager.default.removeItem(at: dir)
    }

    /// Deletes a manual checkpoint by hand. Agent and before-restore ones age out instead.
    public func delete(id: Int) throws {
        guard exists(id) else { throw AgentSnapshotError.notFound(id) }
        guard meta(of: id).kind == .manual else { throw AgentSnapshotError.notDeletable(id) }
        try remove(n: id)
    }

    /// Keeps the newest `keepAgent` agent checkpoints and the newest `keepOther` manual or before-restore ones; each
    /// group drops its own oldest. A protected checkpoint is never dropped.
    public func prune(keepAgent: Int = Self.agentKept, keepOther: Int = Self.otherKept, protecting: Set<Int> = []) throws {
        removeTempDirectories()
        let entries = list().reversed()  // oldest first
        for (group, cap) in [(entries.filter { $0.meta.kind == .agent }, keepAgent), (entries.filter { $0.meta.kind != .agent }, keepOther)] {
            for old in group.dropLast(max(cap, 0)) where !protecting.contains(old.id) { try remove(n: old.id) }
        }
    }

    /// Removes the chat's agent checkpoints. Project-level ones stay: they outlive every chat.
    public func removeAll() throws {
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try FileManager.default.removeItem(at: root)
    }

    private func removeTempDirectories() {
        for directory in [root, projectRoot] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.hasPrefix(Self.tempPrefix) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }
}
