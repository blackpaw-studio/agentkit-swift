import Foundation

/// File-backed project store rooted at `Documents/Projects`. Root, UUID and clock are injected.
public struct ProjectStore {
    public static let manifestName = "project.json"
    public static let lastBuildName = "last-build.json"
    public static let lastLaunchName = "last-launch.json"
    public static let bundlePrefix = "studio.blackpaw.guest.p"

    public let root: URL
    private let makeUUID: () -> UUID
    private let now: () -> Date
    /// Called after a project is created, renamed, re-iconed or deleted, so what mirrors the project list (the
    /// Shortcuts and Spotlight app parameters) can refresh without the store knowing about it.
    private let didChangeProjects: @Sendable () -> Void
    /// The global default SDK, read when a project is created so the project keeps it from then on.
    private let defaultSDKVersion: @Sendable () -> String
    /// File names (compared without case) no project file may have, besides the tests build's own main: the app keeps them
    /// for sources it adds to every build. Every name the store takes is checked against them.
    public let reservedFileNames: [String]
    /// The files at a project's root the app opted in to, besides the Swift sources. They are never in `fileOrder`.
    public let rootFiles: [RootFile]
    /// The app's own name for `.supplied`: projects created here are saved under it, and manifests that use it open as
    /// `.supplied`. Nil saves them as `supplied`, and an unknown template name fails to load, as it always has.
    private let suppliedTemplateName: String?

    /// Whether `name` can stand for `.supplied` on disk: not empty, and not another template's name, which would reopen a
    /// supplied project as that template.
    public static func isValidSuppliedTemplateName(_ name: String) -> Bool {
        !name.isEmpty && ProjectTemplate(rawValue: name).map { $0 == .supplied } ?? true
    }

    public init(root: URL, makeUUID: @escaping () -> UUID = UUID.init, now: @escaping () -> Date = Date.init,
                didChangeProjects: @escaping @Sendable () -> Void = {},
                defaultSDKVersion: @escaping @Sendable () -> String = { BuildSettings.legacySDKVersion },
                reservedFileNames: [String] = [], suppliedTemplateName: String? = nil, rootFiles: [RootFile] = []) {
        precondition(suppliedTemplateName.map(Self.isValidSuppliedTemplateName) ?? true,
                     "suppliedTemplateName must not be empty or a built-in template's name")
        precondition(RootFile.areValid(rootFiles, reserved: reservedFileNames),
                     "rootFiles needs distinct, valid, unreserved names and positive size caps")
        self.reservedFileNames = reservedFileNames
        self.rootFiles = rootFiles
        self.suppliedTemplateName = suppliedTemplateName
        self.didChangeProjects = didChangeProjects
        self.defaultSDKVersion = defaultSDKVersion
        self.root = root
        self.makeUUID = makeUUID
        self.now = now
    }

    // MARK: Projects

    /// `isAutomaticName` marks a placeholder name the agent may replace (see `applyAgentName`).
    /// `files` replaces the template's own (a `.supplied` project's come from the app); each name is checked like any
    /// other file's, before anything is written.
    public func create(name: String, isAutomaticName: Bool = false, template: ProjectTemplate = .blank,
                       files: [(name: String, contents: String)]? = nil) throws -> Project {
        let trimmed = try Self.validName(name)
        let files = files ?? template.files
        guard !files.isEmpty else { throw ProjectStoreError.noFiles }
        let accepted = try checkFileNames(files.map(\.name))
        let id = makeUUID()
        let project = Project(id: id, name: trimmed, displayName: trimmed,
                              bundleID: Self.bundleID(for: id),
                              fileOrder: accepted,
                              nameIsAutomatic: isAutomaticName, template: template,
                              build: BuildSettings.default.withSDKVersion(defaultSDKVersion()),
                              suppliedTemplateName: template == .supplied ? suppliedTemplateName : nil)
        let dir = directory(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in files {
            try Data(file.contents.utf8).write(to: dir.appendingPathComponent(file.name), options: .atomic)
        }
        try saveManifest(project)
        didChangeProjects()
        return project
    }

    /// The listed projects that build against this SDK version.
    public func projects(usingSDK version: String) -> [Project] {
        list().projects.filter { $0.build.sdkVersion == version }
    }

    /// The bundle ID a project with this id gets: the prefix and the id's first 8 hex digits.
    public static func bundleID(for id: UUID) -> String {
        bundlePrefix + id.uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
    }

    /// The listed project with exactly this bundle ID, if any.
    public func project(withBundleID bundleID: String) -> Project? {
        list().projects.first { $0.bundleID == bundleID }
    }

    /// Makes a fully written folder (sources, `Assets/`, notes, packages) the project `project`: writes its manifest
    /// there, then renames the folder into the projects folder. `staged` must be on the same volume as `root`.
    @discardableResult
    public func adoptStaged(at staged: URL, project: Project) throws -> Project {
        try Self.encoder.encode(project).write(to: staged.appendingPathComponent(Self.manifestName), options: .atomic)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: staged, to: directory(project.id))
        didChangeProjects()
        return project
    }

    /// Projects sorted by name; directories with a missing or corrupt manifest are reported, not thrown. A projects
    /// folder that doesn't exist is simply no projects; one that exists but can't be read sets `readError`, so
    /// callers that act on "no project matches" (the orphan sweep) can tell that apart from an empty store.
    public func list() -> ProjectListing {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        } catch {
            let missing = Self.isMissingFile(error)
            return ProjectListing(readError: missing ? nil : error, isRootMissing: missing)
        }
        var projects: [Project] = []
        var skipped: [URL] = []
        for dir in entries where (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let p = try? readManifest(in: dir) { projects.append(p) } else { skipped.append(dir) }
        }
        projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return ProjectListing(projects: projects, skipped: skipped.sorted { $0.path < $1.path })
    }

    private static func isMissingFile(_ error: Error) -> Bool {
        let e = error as NSError
        switch (e.domain, e.code) {
        case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError),
             (NSPOSIXErrorDomain, Int(ENOENT)): return true
        default: return false
        }
    }

    /// Loads a project, reconciling `fileOrder` with the `.swift` files on disk and persisting any change.
    public func load(_ id: UUID) throws -> Project {
        var project = try readManifest(in: directory(id))
        let onDisk = try swiftFiles(in: directory(id))
        let order = Self.reconciled(project.fileOrder, with: onDisk)
        let assets = assetStore(for: id)
        assets.purgeTemp(now: now())
        let assetsOnDisk = assets.list().map(\.name)
        let assetOrder = Self.reconciled(project.assetOrder, with: assetsOnDisk)
        if order != project.fileOrder || assetOrder != project.assetOrder {
            project.fileOrder = order
            project.assetOrder = assetOrder
            try saveManifest(project)
        }
        return project
    }

    /// `order` without the names that are gone, then the new ones sorted.
    private static func reconciled(_ order: [String], with onDisk: [String]) -> [String] {
        let present = Set(onDisk)
        let kept = order.filter(present.contains)
        let listed = Set(kept)
        return kept + onDisk.filter { !listed.contains($0) }.sorted()
    }

    /// The project's `Assets/` folder. Writes and deletes through it keep `project.json`'s `assetOrder` current.
    public func assetStore(for id: UUID) -> ProjectAssetStore {
        ProjectAssetStore(directory: directory(id).appendingPathComponent(ProjectAssetStore.folderName),
                          tempDirectory: directory(id).appendingPathComponent(ProjectAssetStore.tempFolderName))
    }

    /// The project's `Attachments/` folder: files the user showed the agent. Never bundled, never part of the asset quota.
    public func attachmentStore(for id: UUID) -> ProjectAttachmentStore {
        ProjectAttachmentStore(directory: directory(id).appendingPathComponent(ProjectAttachmentStore.folderName))
    }

    public func rename(_ id: UUID, to name: String) throws -> Project {
        var project = try load(id)
        let trimmed = try Self.validName(name)
        project.name = trimmed
        project.displayName = trimmed
        project.nameIsAutomatic = false
        try saveManifest(project)
        didChangeProjects()
        return project
    }

    /// Gives the project the agent's name, only while the name is still the automatic placeholder. A name the user
    /// typed, or one the agent already replaced, is never overwritten. Returns whether the name changed.
    public func applyAgentName(_ id: UUID, _ name: String) throws -> Bool {
        var project = try load(id)
        guard project.nameIsAutomatic else { return false }
        let trimmed = try Self.validName(name)
        project.name = trimmed
        project.displayName = trimmed
        project.nameIsAutomatic = false
        try saveManifest(project)
        didChangeProjects()
        return true
    }

    public func setIcon(_ id: UUID, _ icon: AppIcon) throws -> Project {
        var project = try load(id)
        project.icon = icon
        try saveManifest(project)
        didChangeProjects()
        return project
    }

    /// Replaces the project's compiler settings. Saving identical settings writes nothing, so an older manifest stays
    /// as it is until a setting actually changes.
    @discardableResult
    public func setBuildSettings(_ id: UUID, _ settings: BuildSettings) throws -> Project {
        var project = try load(id)
        guard project.build != settings else { return project }
        project.build = settings
        try saveManifest(project)
        didChangeProjects()
        return project
    }

    /// Adds a normalized domain to the project's approved list; approving one twice keeps a single entry.
    @discardableResult
    public func approveDomain(_ domain: String, in id: UUID) throws -> Project {
        var project = try load(id)
        guard !project.allowedDomains.contains(domain) else { return project }
        project.allowedDomains.append(domain)
        try saveManifest(project)
        return project
    }

    /// Sets the asset display order. Names not on disk are dropped and assets not named are appended, as `load` does.
    @discardableResult
    public func setAssetOrder(_ id: UUID, _ order: [String]) throws -> Project {
        var project = try load(id)
        guard project.assetOrder != order else { return project }
        project.assetOrder = order
        try saveManifest(project)
        return try load(id)
    }

    /// Records (or clears) where the project's content was imported from.
    @discardableResult
    public func setOrigin(_ id: UUID, _ origin: ProjectOrigin?) throws -> Project {
        var project = try load(id)
        guard project.origin != origin else { return project }
        project.origin = origin
        try saveManifest(project)
        return project
    }

    /// Replaces the approved list as a whole (restoring a checkpoint, replacing a project on import).
    @discardableResult
    public func setAllowedDomains(_ id: UUID, _ domains: [String]) throws -> Project {
        var project = try load(id)
        guard project.allowedDomains != domains else { return project }
        project.allowedDomains = domains
        try saveManifest(project)
        return project
    }

    @discardableResult
    public func removeDomain(_ domain: String, from id: UUID) throws -> Project {
        var project = try load(id)
        project.allowedDomains.removeAll { $0 == domain }
        try saveManifest(project)
        return project
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: directory(id))
        didChangeProjects()
    }

    // MARK: Files

    public func addFile(_ id: UUID, name: String, contents: String = "") throws -> Project {
        var project = try load(id)
        try checkFileName(name, existing: project.fileOrder)
        try Data(contents.utf8).write(to: directory(id).appendingPathComponent(name), options: .atomic)
        project.fileOrder.append(name)
        try saveManifest(project)
        return project
    }

    public func renameFile(_ id: UUID, from old: String, to new: String) throws -> Project {
        var project = try load(id)
        guard let index = project.fileOrder.firstIndex(of: old) else { throw ProjectStoreError.fileNotFound(old) }
        try checkFileName(new, existing: project.fileOrder.filter { $0 != old })
        let dir = directory(id)
        try FileManager.default.moveItem(at: dir.appendingPathComponent(old), to: dir.appendingPathComponent(new))
        project.fileOrder[index] = new
        try saveManifest(project)
        return project
    }

    public func deleteFile(_ id: UUID, name: String) throws -> Project {
        var project = try load(id)
        guard let index = project.fileOrder.firstIndex(of: name) else { throw ProjectStoreError.fileNotFound(name) }
        try FileManager.default.removeItem(at: directory(id).appendingPathComponent(name))
        project.fileOrder.remove(at: index)
        try saveManifest(project)
        return project
    }

    /// Persists a new file order. `order` must be exactly a permutation of the current files.
    public func reorderFiles(projectID id: UUID, order: [String]) throws -> Project {
        var project = try load(id)
        guard order.count == project.fileOrder.count, Set(order) == Set(project.fileOrder) else {
            throw ProjectStoreError.invalidFileOrder
        }
        project.fileOrder = order
        try saveManifest(project)
        return project
    }

    public func read(file: String, in id: UUID) throws -> String {
        try checkFileName(file, existing: [])
        return try String(contentsOf: directory(id).appendingPathComponent(file), encoding: .utf8)
    }

    public func write(file: String, contents: String, in id: UUID) throws {
        try checkFileName(file, existing: [])
        try Data(contents.utf8).write(to: directory(id).appendingPathComponent(file), options: .atomic)
    }

    // MARK: Paths (app files and Tests/)

    /// Reads an app file or a `Tests/` file.
    public func read(path raw: String, in id: UUID) throws -> String {
        let path = try projectPath(raw)
        return try String(contentsOf: directory(id).appendingPathComponent(path.path), encoding: .utf8)
    }

    /// Writes an existing app file, or creates or replaces a `Tests/` file. A test file is refused when it is named
    /// like an app file or declares `@main`.
    public func write(path raw: String, contents: String, in id: UUID) throws {
        let path = try projectPath(raw)
        guard case .test(let name) = path else { return try write(file: path.fileName, contents: contents, in: id) }
        let appFiles = try load(id).fileOrder
        guard !appFiles.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw ProjectStoreError.testNameClash(path.path)
        }
        guard !TestsRules.declaresMain(contents) else { throw ProjectStoreError.testHasMain(path.path) }
        let folder = directory(id).appendingPathComponent(ProjectLayout.testsFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    /// Deletes a `Tests/` file. App files go through `deleteFile`, which also updates the manifest.
    public func delete(path raw: String, in id: UUID) throws {
        let path = try projectPath(raw)
        guard path.isTest else { _ = try deleteFile(id, name: path.fileName); return }
        let url = directory(id).appendingPathComponent(path.path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ProjectStoreError.fileNotFound(path.path) }
        try FileManager.default.removeItem(at: url)
    }

    /// The project's test files as `Tests/<name>.swift`, sorted. Read from the folder: the manifest doesn't list them.
    public func testFiles(of id: UUID) throws -> [String] {
        let folder = directory(id).appendingPathComponent(ProjectLayout.testsFolder, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try swiftFiles(in: folder).filter { (try? projectPath("\(ProjectLayout.testsFolder)/\($0)")) != nil }
            .sorted().map { "\(ProjectLayout.testsFolder)/\($0)" }
    }

    /// Makes the project exactly `sources`: writes every file, removes `.swift` files not listed, and saves the
    /// manifest last with the new order. Every name is validated first, so nothing is touched if one is bad.
    @discardableResult
    public func replaceSources(of id: UUID, with sources: [(name: String, contents: String)]) throws -> Project {
        try replaceSources(of: id, with: sources, order: sources.map(\.name), keeping: { _ in false })
    }

    /// `replaceSources(of:with:)` that neither writes, renames nor removes a file `isKept` picks, and leaves out a source
    /// whose name differs from such a file's only in case. `order` is the order to put the files in, whichever of them are
    /// there; a kept file it doesn't list goes last. `lost` are files to add before anything else changes, so their text is
    /// there before another copy of it goes; it throws rather than replace a file with one.
    func replaceSources(of id: UUID, with sources: [(name: String, contents: String)], order: [String],
                        keeping isKept: (String) -> Bool, bringingBack lost: [(name: String, contents: Data)] = []) throws -> Project {
        _ = try checkFileNames(sources.map(\.name))
        var project = try readManifest(in: directory(id))
        let dir = directory(id)
        for file in lost { try Self.create(dir.appendingPathComponent(file.name), file.contents) }
        // On a case-insensitive volume a write keeps an existing file's spelling, and the stale pass below would
        // then delete it as "not listed". Give such a file the requested spelling first (via a temp name, since a
        // case-only move can collide with itself).
        let existing = try swiftFiles(in: dir)
        let kept = existing.filter(isKept), keptNames = CaseInsensitiveNames(kept)
        let sources = sources.filter { keptNames.firstMatch($0.name) == nil }
        let spelled = Set(existing), caseless = CaseInsensitiveNames(existing)
        for source in sources where !spelled.contains(source.name) {
            guard let other = caseless.firstMatch(source.name) else { continue }
            let temp = dir.appendingPathComponent(".replace-\(UUID().uuidString).tmp")
            try FileManager.default.moveItem(at: dir.appendingPathComponent(other), to: temp)
            try FileManager.default.moveItem(at: temp, to: dir.appendingPathComponent(source.name))
        }
        for source in sources {
            try Data(source.contents.utf8).write(to: dir.appendingPathComponent(source.name), options: .atomic)
        }
        let listed = Set(sources.map(\.name) + kept)
        for stale in try swiftFiles(in: dir) where !listed.contains(stale) {
            try FileManager.default.removeItem(at: dir.appendingPathComponent(stale))
        }
        var placed = Set<String>()
        project.fileOrder = (order + Self.reconciled(project.fileOrder, with: kept)).filter { listed.contains($0) && placed.insert($0).inserted }
        try saveManifest(project)
        return project
    }

    /// Writes a file that isn't there yet, whole or not at all. Throws when something has its name, and leaves that alone.
    private static func create(_ url: URL, _ contents: Data) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".replace-\(UUID().uuidString).tmp")
        do {
            try contents.write(to: temp)
            try FileManager.default.moveItem(at: temp, to: url)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// Copies the project's files into `destination` and returns the copies in `fileOrder` order.
    /// With `includeTests` (a tests build) it also copies `Tests/*.swift` into `destination/Tests/`, after the app's files.
    public func snapshotSources(of id: UUID, to destination: URL, includeTests: Bool = false) throws -> [URL] {
        let app = try copySources(load(id).fileOrder, of: id, to: destination)
        guard includeTests else { return try PreviewSnapshot.rejectingHalfTyped(app, in: destination) }
        let fm = FileManager.default
        let testsDir = directory(id).appendingPathComponent(ProjectLayout.testsFolder)
        guard fm.fileExists(atPath: testsDir.path) else { return try PreviewSnapshot.rejectingHalfTyped(app, in: destination) }
        try fm.createDirectory(at: destination.appendingPathComponent(ProjectLayout.testsFolder), withIntermediateDirectories: true)
        let all = try app + copySources(swiftFiles(in: testsDir).sorted().map { "\(ProjectLayout.testsFolder)/\($0)" }, of: id, to: destination)
        return try PreviewSnapshot.rejectingHalfTyped(all, in: destination)
    }

    /// Copies the project's files, rewrites the chosen one's copy and adds the generated main. Throws
    /// `PreviewSnapshotError` when the preview isn't there or the code mustn't reach the compiler.
    public func snapshotPreview(of id: UUID, to destination: URL, file: String, index: Int) throws -> PreviewSources {
        try PreviewSnapshot.prepare(copySources(load(id).fileOrder, of: id, to: destination), file: file, index: index, in: destination)
    }

    private func copySources(_ names: [String], of id: UUID, to destination: URL) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        return try names.map { name in
            let target = destination.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: directory(id).appendingPathComponent(name), to: target)
            return target
        }
    }

    // MARK: Last build

    public func lastBuild(_ id: UUID) throws -> LastBuild? {
        let url = directory(id).appendingPathComponent(Self.lastBuildName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Self.decoder.decode(LastBuild.self, from: Data(contentsOf: url))
    }

    public func saveLastBuild(_ build: LastBuild, for id: UUID) throws {
        try Self.encoder.encode(build).write(to: directory(id).appendingPathComponent(Self.lastBuildName), options: .atomic)
    }

    // MARK: Last launch

    private struct LaunchStamp: Codable { let launchedAt: Date }

    /// When the project's installed app was last launched, or nil if never (or the sidecar is unreadable).
    public func lastLaunch(_ id: UUID) -> Date? {
        let url = directory(id).appendingPathComponent(Self.lastLaunchName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? Self.decoder.decode(LaunchStamp.self, from: data))?.launchedAt
    }

    public func saveLastLaunch(_ id: UUID, at date: Date) throws {
        try Self.encoder.encode(LaunchStamp(launchedAt: date))
            .write(to: directory(id).appendingPathComponent(Self.lastLaunchName), options: .atomic)
    }

    // MARK: Internals

    public func directory(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString) }

    private func readManifest(in dir: URL) throws -> Project {
        let decoder = Self.decoder
        if let suppliedTemplateName { decoder.userInfo[Project.suppliedTemplateNameKey] = suppliedTemplateName }
        return try decoder.decode(Project.self, from: Data(contentsOf: dir.appendingPathComponent(Self.manifestName)))
    }

    private func saveManifest(_ project: Project) throws {
        try Self.encoder.encode(project).write(
            to: directory(project.id).appendingPathComponent(Self.manifestName), options: .atomic)
    }

    private func swiftFiles(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasSuffix(".swift") && !$0.hasPrefix(".") }
    }

    public static func validName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProjectStoreError.emptyName }
        return trimmed
    }

    /// `validateFileName` with this store's reserved names.
    func checkFileName(_ name: String, existing: [String]) throws {
        try Self.validateFileName(name, existing: existing, reserved: reservedFileNames)
    }

    /// Checks names in order, each against the ones before it, and returns them.
    func checkFileNames(_ names: [String]) throws -> [String] {
        var earlier = CaseInsensitiveNames()
        for name in names { try checkFileName(name, addingTo: &earlier) }
        return names
    }

    /// `checkFileName(_:existing:)` for a caller that collects many names: refuses `name` if `earlier` has it, else adds it.
    func checkFileName(_ name: String, addingTo earlier: inout CaseInsensitiveNames) throws {
        try checkFileName(name, existing: [])
        guard earlier.firstMatch(name) == nil else { throw ProjectStoreError.duplicateFileName(name) }
        earlier.insert(name)
    }

    /// Parses an app or `Tests/` path the way this store does, reserved names included.
    public func projectPath(_ raw: String) throws -> ProjectPath { try ProjectPath(raw, reserved: reservedFileNames) }

    public static func validateFileName(_ name: String, existing: [String], reserved: [String] = []) throws {
        let stem = name.dropLast(".swift".count)
        guard name.hasSuffix(".swift"), !stem.isEmpty,
              !name.hasPrefix("."), !name.contains("/"), !name.contains(".."),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw ProjectStoreError.invalidFileName(name) }
        // The tests build writes its generated main under this name; an app file of it would be dropped silently.
        // Likewise any name the app reserves for a source it adds to every build, which the agent must never see or touch.
        if ([ProjectLayout.testMainFileName] + reserved).contains(where: { name.caseInsensitiveCompare($0) == .orderedSame }) {
            throw ProjectStoreError.invalidFileName(name)
        }
        if existing.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            throw ProjectStoreError.duplicateFileName(name)
        }
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
