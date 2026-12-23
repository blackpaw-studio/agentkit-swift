import Foundation

/// A file at a project's root, besides its Swift sources, that an app opts in to with `ProjectStore(rootFiles:)`.
public struct RootFile: Equatable, Hashable, Sendable {
    /// The exact file name; nothing that differs from it, in case or otherwise, means this file.
    public let name: String
    /// The largest the file may be, in bytes, to be read or written.
    public let maxBytes: Int
    /// The agent may read, write, edit, delete and search it, as UTF-8 text. Otherwise it only sees that it is there.
    public let isAgentEditable: Bool

    public init(name: String, maxBytes: Int, isAgentEditable: Bool) {
        self.name = name; self.maxBytes = maxBytes; self.isAgentEditable = isAgentEditable
    }

    /// Whether `name` can be a root file: a plain ASCII name (letters, digits, `.`, `_`, `-`) that doesn't start with a
    /// dot, isn't a Swift source and isn't something the project folder already holds (compared without case).
    public static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("..")
            && name.utf8.allSatisfy { allowedBytes.contains($0) }
            && !name.lowercased().hasSuffix(".swift")
            && !takenNames.contains { name.caseInsensitiveCompare($0) == .orderedSame }
    }

    private static let allowedBytes = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-".utf8)

    private static var takenNames: [String] {
        [ProjectStore.manifestName, ProjectStore.lastBuildName, ProjectStore.lastLaunchName, PackagesResolved.fileName,
         ProjectAssetStore.folderName, ProjectAttachmentStore.folderName, ProjectLayout.testsFolder, "agent"]
    }

    /// Whether a store can take `files`: every name valid, none reserved or listed twice, every size cap positive.
    static func areValid(_ files: [RootFile], reserved: [String]) -> Bool {
        let names = files.map { $0.name.lowercased() }
        return Set(names).count == names.count && Set(names).isDisjoint(with: reserved.map { $0.lowercased() })
            && files.allSatisfy { isValidName($0.name) && $0.maxBytes > 0 }
    }
}
