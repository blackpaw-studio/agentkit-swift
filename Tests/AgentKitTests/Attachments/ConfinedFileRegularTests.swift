import Foundation
import Testing
@testable import AgentKit

/// `regularFileExists` looks at one name without listing the folder or reading the file: what a host does with a
/// guest-controlled folder when it only needs to know whether a marker is there.
@Suite struct ConfinedFileRegularTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("confined-regular-\(UUID().uuidString)")
    private let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-regular-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data().write(to: outside.appendingPathComponent("marker"))
    }

    @Test func anEmptyRegularFileCounts() throws {
        try Data().write(to: root.appendingPathComponent("a/marker"))
        #expect(ConfinedFile.regularFileExists(under: root, path: ["a", "marker"]))
    }

    @Test func aMissingNameDoesNot() {
        #expect(!ConfinedFile.regularFileExists(under: root, path: ["a", "marker"]))
    }

    @Test func aSymlinkAFolderAndALinkedFolderDoNot() throws {
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("a/marker"),
                                                   withDestinationURL: outside.appendingPathComponent("marker"))
        #expect(!ConfinedFile.regularFileExists(under: root, path: ["a", "marker"]))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a/dir"), withIntermediateDirectories: false)
        #expect(!ConfinedFile.regularFileExists(under: root, path: ["a", "dir"]))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)
        #expect(!ConfinedFile.regularFileExists(under: root, path: ["link", "marker"]))
    }

    @Test func aBadComponentIsRefused() {
        #expect(!ConfinedFile.regularFileExists(under: root, path: ["..", "marker"]))
        #expect(!ConfinedFile.regularFileExists(under: root, path: []))
    }
}
