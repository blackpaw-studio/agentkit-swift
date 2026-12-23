import Testing
import Foundation
@testable import AgentKit

private let plist = RootFile(name: "Info.plist", maxBytes: 64, isAgentEditable: true)
private let icon = RootFile(name: "AppIcon.png", maxBytes: 64, isAgentEditable: false)
private let notes = RootFile(name: "Notes.txt", maxBytes: 64, isAgentEditable: true)
private let badge = RootFile(name: "Badge.png", maxBytes: 64, isAgentEditable: false)
private let pixels = Data([0x89, 0x50, 0x00, 0xFF, 0x0A])

private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("RootSnapshotTests-\(UUID().uuidString)")
    let store: ProjectStore
    let project: Project
    let snapshots: AgentSnapshotStore

    init(_ rootFiles: [RootFile] = [plist, icon]) throws {
        store = ProjectStore(root: root, rootFiles: rootFiles)
        project = try store.create(name: "T")
        snapshots = AgentSnapshotStore(store: store, projectID: project.id)
    }

    /// The same project as a store with other root files sees it.
    func reopened(_ rootFiles: [RootFile]) -> AgentSnapshotStore {
        AgentSnapshotStore(store: ProjectStore(root: root, rootFiles: rootFiles), projectID: project.id)
    }

    func url(_ name: String) -> URL { store.directory(project.id).appendingPathComponent(name) }
    func put(_ name: String, _ data: Data) throws { try data.write(to: url(name)) }
    func data(_ name: String) -> Data? { try? Data(contentsOf: url(name)) }
}

@Suite struct RootFileSnapshotTests {
    @Test func undoRestoresTheBytesAndRemovesAFileThatWasNotThere() throws {
        let fx = try Fixture([plist, notes])
        try fx.put("Notes.txt", pixels)
        try fx.snapshots.take(n: 0)
        try fx.put("Notes.txt", Data("replaced".utf8))
        try fx.put("Info.plist", Data("added".utf8))
        try fx.snapshots.restoreLatest()
        #expect(fx.data("Notes.txt") == pixels)
        #expect(fx.data("Info.plist") == nil)
    }

    /// Undo leaves no checkpoint behind, so a file only the user can change isn't its to take back.
    @Test func undoLeavesAFileTheAgentCannotEditAsTheUserHasIt() throws {
        let fx = try Fixture([plist, icon, badge])
        try fx.put("Badge.png", Data("then".utf8))
        try fx.snapshots.take(n: 0)
        try fx.put("AppIcon.png", pixels)
        try fx.put("Badge.png", Data("now".utf8))
        try fx.snapshots.restoreLatest()
        #expect(fx.data("AppIcon.png") == pixels)
        #expect(fx.data("Badge.png") == Data("now".utf8))
    }

    @Test func undoIsNotStoppedByAFolderWhereAFileItLeavesAloneGoes() throws {
        let fx = try Fixture()
        try fx.put("AppIcon.png", pixels)
        try fx.snapshots.take(n: 0)
        try FileManager.default.removeItem(at: fx.url("AppIcon.png"))
        try FileManager.default.createDirectory(at: fx.url("AppIcon.png"), withIntermediateDirectories: false)
        try fx.put("Info.plist", Data("added".utf8))
        try fx.snapshots.restoreLatest()
        #expect(fx.data("Info.plist") == nil)
    }

    @Test(arguments: ["restore", "restoreExactly", "rollBack"])
    func everyOtherRestoreBringsBackAFileTheAgentCannotEdit(way: String) throws {
        let fx = try Fixture([plist, icon, badge])
        try fx.put("AppIcon.png", pixels)
        let id = try fx.snapshots.takeNext(kind: .manual, label: "c")
        try fx.put("AppIcon.png", Data("replaced".utf8))
        try fx.put("Badge.png", Data("added".utf8))
        switch way {
        case "restore": _ = try fx.snapshots.restore(id: id)
        case "restoreExactly": try fx.snapshots.restoreExactly(id: id)
        default: try fx.snapshots.rollBack(to: id)
        }
        #expect(fx.data("AppIcon.png") == pixels)
        #expect(fx.data("Badge.png") == nil)
    }

    @Test func undoBringsBackADeletedRootFile() throws {
        let fx = try Fixture()
        try fx.put("Info.plist", Data("kept".utf8))
        try fx.snapshots.take(n: 0)
        try FileManager.default.removeItem(at: fx.url("Info.plist"))
        try fx.snapshots.restoreLatest()
        #expect(fx.data("Info.plist") == Data("kept".utf8))
    }

    /// The size cap limits the agent's tools, not what a checkpoint keeps.
    @Test func anOversizedFileIsStillKeptByteForByte() throws {
        let fx = try Fixture()
        let big = Data(repeating: 7, count: 200)
        try fx.put("Info.plist", big)
        try fx.snapshots.take(n: 0)
        try fx.put("Info.plist", Data())
        try fx.snapshots.restoreLatest()
        #expect(fx.data("Info.plist") == big)
    }

    @Test func aCheckpointTakenWithoutRootFilesLeavesThemAlone() throws {
        let fx = try Fixture()
        try fx.reopened([]).take(n: 0)
        try fx.put("Info.plist", Data("later".utf8))
        try fx.snapshots.restoreLatest()
        #expect(fx.data("Info.plist") == Data("later".utf8))
    }

    @Test func aFileEnabledAfterTheCheckpointIsLeftAlone() throws {
        let fx = try Fixture([plist, notes])
        try fx.reopened([plist]).take(n: 0)
        try fx.put("Notes.txt", pixels)
        try fx.snapshots.restoreLatest()
        #expect(fx.data("Notes.txt") == pixels)
    }

    @Test func aStoreThatNoLongerEnablesAFileLeavesItAlone() throws {
        let fx = try Fixture()
        try fx.snapshots.take(n: 0)
        try fx.put("Info.plist", Data("later".utf8))
        try fx.reopened([]).restoreLatest()
        #expect(fx.data("Info.plist") == Data("later".utf8))
    }

    @Test func aLinkAtARootNameIsNeitherKeptNorFollowedByARestore() throws {
        let fx = try Fixture()
        let outside = fx.root.appendingPathComponent("outside")
        try Data("secret".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: fx.url("Info.plist"), withDestinationURL: outside)
        try fx.snapshots.take(n: 0)
        try fx.snapshots.restoreLatest()
        #expect(try Data(contentsOf: outside) == Data("secret".utf8))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: fx.url("Info.plist").path) == outside.path)
    }

    @Test func aLinkPutWhereACheckpointHasAFileIsReplacedNotWrittenThrough() throws {
        let fx = try Fixture()
        try fx.put("Info.plist", Data("mine".utf8))
        try fx.snapshots.take(n: 0)
        let outside = fx.root.appendingPathComponent("outside")
        try Data("secret".utf8).write(to: outside)
        try FileManager.default.removeItem(at: fx.url("Info.plist"))
        try FileManager.default.createSymbolicLink(at: fx.url("Info.plist"), withDestinationURL: outside)
        try fx.snapshots.restoreLatest()
        #expect(fx.data("Info.plist") == Data("mine".utf8))
        #expect(try Data(contentsOf: outside) == Data("secret".utf8))
    }

    @Test func aFolderInTheWayStopsTheRestoreBeforeAnythingChanges() throws {
        let fx = try Fixture()
        try fx.put("Info.plist", Data("mine".utf8))
        try fx.snapshots.take(n: 0)
        try FileManager.default.removeItem(at: fx.url("Info.plist"))
        try FileManager.default.createDirectory(at: fx.url("Info.plist"), withIntermediateDirectories: false)
        try fx.store.write(file: "App.swift", contents: "// later", in: fx.project.id)
        #expect(throws: (any Error).self) { try fx.snapshots.restoreLatest() }
        #expect(try fx.store.read(file: "App.swift", in: fx.project.id) == "// later")
    }

    @Test func changedRootFilesCountAsDifferences() throws {
        let fx = try Fixture()
        try fx.put("AppIcon.png", pixels)
        let id = try fx.snapshots.take(n: 0)
        #expect(try fx.snapshots.diffCount(id: id) == 0)
        #expect(try !fx.snapshots.sourcesChanged(since: id))
        try fx.put("Info.plist", Data("added".utf8))
        try fx.put("AppIcon.png", Data("changed".utf8))
        #expect(try fx.snapshots.diffCount(id: id) == 2)
        #expect(try fx.snapshots.sourcesChanged(since: id))
    }

    @Test func restoringAnOlderCheckpointCanItselfBeUndone() throws {
        let fx = try Fixture()
        let id = try fx.snapshots.takeNext(kind: .manual, label: "empty")
        try fx.put("Info.plist", Data("work".utf8))
        let result = try fx.snapshots.restore(id: id)
        #expect(fx.data("Info.plist") == nil)
        _ = try fx.snapshots.restore(id: #require(result.beforeRestoreID))
        #expect(fx.data("Info.plist") == Data("work".utf8))
    }

    @Test func aFolderWrittenElsewhereCarriesTheRootFiles() throws {
        let fx = try Fixture()
        try fx.put("Info.plist", Data("then".utf8))
        let folder = fx.root.appendingPathComponent("history/1")
        try fx.snapshots.write(to: folder)
        try fx.put("Info.plist", Data("now".utf8))
        #expect(AgentSnapshotStore.isComplete(folder))
        try fx.snapshots.restoreExactly(from: folder)
        #expect(fx.data("Info.plist") == Data("then".utf8))
    }

    @Test func aCheckpointMissingARootFileItRecordedIsDamaged() throws {
        let fx = try Fixture()
        try fx.put("Info.plist", Data("mine".utf8))
        let folder = fx.root.appendingPathComponent("history/1")
        try fx.snapshots.write(to: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("RootFiles/Info.plist"))
        #expect(!AgentSnapshotStore.isComplete(folder))
        #expect(throws: AgentSnapshotError.self) { try fx.snapshots.restoreExactly(from: folder) }
        #expect(fx.data("Info.plist") == Data("mine".utf8))
    }

    /// A record edited by hand can't name a file the store didn't opt in to.
    @Test func aRecordNamingAnotherFileChangesNothingOutsideTheRootFiles() throws {
        let fx = try Fixture()
        let folder = fx.root.appendingPathComponent("history/1")
        try fx.snapshots.write(to: folder)
        try Data(#"{"covered":["project.json","../outside"],"present":[]}"#.utf8)
            .write(to: folder.appendingPathComponent("root-files.json"))
        try fx.snapshots.restoreExactly(from: folder)
        #expect(fx.data("project.json") != nil)
    }
}
