import Testing
import Foundation
@testable import AgentKit

private let plist = RootFile(name: "Info.plist", maxBytes: 64, isAgentEditable: true)
private let icon = RootFile(name: "Icon.png", maxBytes: 64, isAgentEditable: false)

private func makeStore(_ rootFiles: [RootFile] = [plist, icon]) throws -> (ProjectStore, Project) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("RootFileTests-\(UUID().uuidString)")
    let store = ProjectStore(root: root, rootFiles: rootFiles)
    return (store, try store.create(name: "T"))
}

@Suite struct ProjectStoreRootFileTests {
    @Test func binaryBytesRoundTripAndDeleteRemovesThem() throws {
        let (store, project) = try makeStore()
        let bytes = Data([0x89, 0x50, 0x00, 0xFF])
        try store.writeRootFile("Icon.png", data: bytes, in: project.id)
        #expect(try store.readRootFile("Icon.png", in: project.id) == bytes)
        try store.deleteRootFile("Icon.png", in: project.id)
        #expect(try store.readRootFile("Icon.png", in: project.id) == nil)
    }

    @Test func rootFilesNeverJoinTheSources() throws {
        let (store, project) = try makeStore()
        try store.writeRootFile("Info.plist", data: Data("<plist/>".utf8), in: project.id)
        #expect(try store.load(project.id).fileOrder == project.fileOrder)
        let snapshot = store.root.appendingPathComponent("build")
        let copied = try store.snapshotSources(of: project.id, to: snapshot, includeTests: true)
        #expect(copied.map(\.lastPathComponent) == project.fileOrder)
        _ = try store.replaceSources(of: project.id, with: [("App.swift", "// only")])
        #expect(try store.readRootFile("Info.plist", in: project.id) == Data("<plist/>".utf8))
    }

    @Test(arguments: ["Info.plist", "info.plist", "../Info.plist", "Tests/Info.plist", "project.json"])
    func aNameTheStoreDidNotEnableIsRefused(name: String) throws {
        let (store, project) = try makeStore([])
        #expect(throws: RootFileError.notEnabled(name)) { try store.writeRootFile(name, data: Data(), in: project.id) }
        #expect(throws: RootFileError.notEnabled(name)) { try store.readRootFile(name, in: project.id) }
        #expect(throws: RootFileError.notEnabled(name)) { try store.deleteRootFile(name, in: project.id) }
    }

    @Test func anOversizedFileIsNeitherWrittenNorRead() throws {
        let (store, project) = try makeStore()
        let big = Data(repeating: 1, count: 65)
        #expect(throws: RootFileError.tooLarge(name: "Info.plist", bytes: 65, maxBytes: 64)) {
            try store.writeRootFile("Info.plist", data: big, in: project.id)
        }
        #expect(try store.readRootFile("Info.plist", in: project.id) == nil)
        try big.write(to: store.directory(project.id).appendingPathComponent("Info.plist"))
        #expect(throws: RootFileError.tooLarge(name: "Info.plist", bytes: 65, maxBytes: 64)) {
            try store.readRootFile("Info.plist", in: project.id)
        }
    }

    @Test func aSymbolicLinkIsNeverFollowed() throws {
        let (store, project) = try makeStore()
        let outside = store.root.appendingPathComponent("outside.txt")
        try Data("secret".utf8).write(to: outside)
        let link = store.directory(project.id).appendingPathComponent("Info.plist")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let refusal = RootFileError.notPlainFile("Info.plist")
        #expect(throws: refusal) { try store.readRootFile("Info.plist", in: project.id) }
        #expect(throws: refusal) { try store.writeRootFile("Info.plist", data: Data("x".utf8), in: project.id) }
        #expect(throws: refusal) { try store.deleteRootFile("Info.plist", in: project.id) }
        #expect(try Data(contentsOf: outside) == Data("secret".utf8))
    }

    @Test func aFolderInTheWayIsRefusedAndKept() throws {
        let (store, project) = try makeStore()
        let folder = store.directory(project.id).appendingPathComponent("Info.plist")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let refusal = RootFileError.notPlainFile("Info.plist")
        #expect(throws: refusal) { try store.readRootFile("Info.plist", in: project.id) }
        #expect(throws: refusal) { try store.deleteRootFile("Info.plist", in: project.id) }
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    /// On a case-insensitive volume the other spelling answers to the root file's name; it still isn't that file.
    /// On a case-sensitive one the two are unrelated, so the root file is simply absent.
    @Test func aFileSpelledDifferentlyIsNeverReadOrDeleted() throws {
        let (store, project) = try makeStore()
        let other = store.directory(project.id).appendingPathComponent("info.plist")
        try Data("other".utf8).write(to: other)
        #expect((try? store.readRootFile("Info.plist", in: project.id)) ?? nil == nil)
        try? store.deleteRootFile("Info.plist", in: project.id)
        #expect(try Data(contentsOf: other) == Data("other".utf8))
    }

    @Test(arguments: ["Info.plist", "App.entitlements", "Icon-2_x.png"])
    func plainNamesAreValid(name: String) {
        #expect(RootFile.isValidName(name))
    }

    @Test(arguments: ["", ".hidden", "a/b", "..", "a..b", "App.swift", "App.SWIFT", "Project.json", "last-build.json",
                      "last-launch.json", "Packages.resolved", "assets", "Attachments", "Tests", "agent", "naïve.txt",
                      "a b", "a\n"])
    func namesThatCouldEscapeOrClashAreNot(name: String) {
        #expect(!RootFile.isValidName(name))
    }
}
