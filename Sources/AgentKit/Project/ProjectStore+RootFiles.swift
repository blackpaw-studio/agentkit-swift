import Foundation

/// Why a root file couldn't be used.
enum RootFileError: Error, Equatable, Sendable, AudienceDescribing {
    /// Not one of the store's root files.
    case notEnabled(String)
    /// A link, a folder or a file spelled differently is where the root file would be.
    case notPlainFile(String)
    case tooLarge(name: String, bytes: Int, maxBytes: Int)
    /// The agent asked to use a file it may only see.
    case notEditable(String)
    case notText(String)

    func description(for audience: TextAudience) -> String { text.string(for: audience) }

    private var text: LocalizedStringResource {
        switch self {
        case .notEnabled(let name):
            LocalizedStringResource("“\(name)” isn't a file this app keeps at the project root.", bundle: .module)
        case .notPlainFile(let name):
            LocalizedStringResource("“\(name)” can't be used: a link, a folder or a file spelled differently is in its place.", bundle: .module)
        case .tooLarge(let name, let bytes, let maxBytes):
            LocalizedStringResource("“\(name)” is \(String(bytes)) bytes; it can be at most \(String(maxBytes)) bytes.", bundle: .module)
        case .notEditable(let name):
            LocalizedStringResource("“\(name)” is managed by the app. It can't be read, changed or deleted here.", bundle: .module)
        case .notText(let name):
            LocalizedStringResource("“\(name)” isn't valid UTF-8 text.", bundle: .module)
        }
    }
}

/// What is at a root file's name. Links are never followed.
enum RootFileEntry: Equatable {
    case absent
    case file
    /// A link, a folder, any other odd entry, or (on a case-insensitive volume) a file spelled differently.
    case blocked

    static func at(_ name: String, in directory: URL) throws -> RootFileEntry {
        var info = stat()
        guard lstat(directory.appendingPathComponent(name).path, &info) == 0 else {
            guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return .absent
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return .blocked }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        return names.contains { $0.utf8.elementsEqual(name.utf8) } ? .file : .blocked
    }
}

extension ProjectStore {
    /// The store's root file of exactly this name (`==` would also match another Unicode form, but names are ASCII).
    func rootFile(named name: String) -> RootFile? { rootFiles.first { $0.name == name } }

    /// The root file as text; nil when it is absent, not enabled, too large or not UTF-8.
    package func rootFileText(_ name: String, in id: UUID) -> String? {
        ((try? readRootFile(name, in: id)) ?? nil).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// The enabled root files the project has, in the order the store was given them.
    func existingRootFiles(in id: UUID) throws -> [RootFile] {
        try rootFiles.filter { try RootFileEntry.at($0.name, in: directory(id)) == .file }
    }

    /// The root file's bytes, or nil when there is none.
    func readRootFile(_ name: String, in id: UUID) throws -> Data? {
        let (file, entry) = try rootEntry(name, in: id)
        guard entry == .file else { return nil }
        // Opened without following a link, and measured on what was opened, so a swap after the check gains nothing.
        let descriptor = open(directory(id).appendingPathComponent(file.name).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw RootFileError.notPlainFile(name) }
        guard info.st_size <= file.maxBytes else {
            throw RootFileError.tooLarge(name: name, bytes: Int(info.st_size), maxBytes: file.maxBytes)
        }
        return try handle.readToEnd() ?? Data()
    }

    func writeRootFile(_ name: String, data: Data, in id: UUID) throws {
        let (file, _) = try rootEntry(name, in: id)
        guard data.count <= file.maxBytes else {
            throw RootFileError.tooLarge(name: name, bytes: data.count, maxBytes: file.maxBytes)
        }
        try data.write(to: directory(id).appendingPathComponent(file.name), options: .atomic)
    }

    func deleteRootFile(_ name: String, in id: UUID) throws {
        let (file, entry) = try rootEntry(name, in: id)
        guard entry == .file else { throw ProjectStoreError.fileNotFound(name) }
        try FileManager.default.removeItem(at: directory(id).appendingPathComponent(file.name))
    }

    /// The enabled file of that name and what is there now; throws when the name isn't enabled or something else is.
    private func rootEntry(_ name: String, in id: UUID) throws -> (RootFile, RootFileEntry) {
        guard let file = rootFile(named: name) else { throw RootFileError.notEnabled(name) }
        let entry = try RootFileEntry.at(file.name, in: directory(id))
        guard entry != .blocked else { throw RootFileError.notPlainFile(name) }
        return (file, entry)
    }
}
