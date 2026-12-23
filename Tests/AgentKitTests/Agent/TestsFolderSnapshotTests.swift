import Testing
import Foundation
@testable import AgentKit

private struct Fixture {
    let store: ProjectStore
    let project: Project
    let snapshots: AgentSnapshotStore

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TestsSnapshotTests-\(UUID().uuidString)")
        store = ProjectStore(root: root)
        project = try store.create(name: "T")
        snapshots = AgentSnapshotStore(store: store, projectID: project.id)
    }

    var directory: URL { store.directory(project.id) }
    var testsFolder: URL { directory.appendingPathComponent("Tests") }
    var hasTestsFolder: Bool { FileManager.default.fileExists(atPath: testsFolder.path) }
    var testFiles: [String] { get throws { try store.testFiles(of: project.id) } }

    func write(_ path: String, _ contents: String) throws { try store.write(path: path, contents: contents, in: project.id) }
    func read(_ path: String) throws -> String { try store.read(path: path, in: project.id) }
    /// Writes any file under `Tests/`, whether or not the agent's tools could.
    func put(_ name: String, _ contents: String) throws {
        let url = testsFolder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }
    func text(_ name: String) -> String? { try? String(contentsOf: testsFolder.appendingPathComponent(name), encoding: .utf8) }
    func removeTests() throws { try FileManager.default.removeItem(at: testsFolder) }
    func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains(".restore-") }
    }

    /// The folder of a checkpoint taken with `takeNext`.
    func folder(of id: Int) -> URL {
        directory.appendingPathComponent(id < 0 ? "agent/checkpoints/\(-(id + 1))" : "agent/snapshots/\(id)")
    }
    /// Makes a checkpoint what one written before `Tests/` was covered looks like.
    func forgetTests(_ id: Int) throws {
        try? FileManager.default.removeItem(at: folder(of: id).appendingPathComponent("Tests"))
        try FileManager.default.removeItem(at: folder(of: id).appendingPathComponent("tests.json"))
    }
}

@Suite struct TestsFolderSnapshotTests {
    @Test func restoringTheCheckpointTakenBeforeAnImportBringsTheTestsBack() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// mine")
        let id = try fx.snapshots.takeNext(kind: .manual, label: "Before import", includesSettings: true)
        try fx.removeTests()
        _ = try fx.snapshots.restore(id: id)
        #expect(try fx.testFiles == ["Tests/AppTests.swift"])
        #expect(try fx.read("Tests/AppTests.swift") == "// mine")
        #expect(try fx.leftovers().isEmpty)
    }

    @Test func rollingBackAFailedImportBringsTheTestsBack() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// mine")
        let id = try fx.snapshots.takeNext(kind: .manual, label: "Before import", includesSettings: true)
        try fx.removeTests()
        try fx.write("Tests/ImportedTests.swift", "// theirs")
        try fx.snapshots.rollBack(to: id)
        #expect(try fx.testFiles == ["Tests/AppTests.swift"])
    }

    @Test func aProjectThatHadNoTestsHasNoneAfterARestore() throws {
        let fx = try Fixture()
        let id = try fx.snapshots.takeNext(kind: .manual, label: "Before import")
        try fx.write("Tests/ImportedTests.swift", "// theirs")
        _ = try fx.snapshots.restore(id: id)
        #expect(!fx.hasTestsFolder)
    }

    @Test func aCheckpointFromBeforeTestsWereCoveredLeavesThemAlone() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// then")
        let manual = try fx.snapshots.takeNext(kind: .manual, label: "old")
        let agent = try fx.snapshots.takeNext(kind: .agent, label: "old")
        try fx.forgetTests(manual)
        try fx.forgetTests(agent)
        try fx.write("Tests/AppTests.swift", "// now")
        #expect(try fx.snapshots.diffCount(id: manual) == 0)
        _ = try fx.snapshots.restore(id: manual)
        #expect(try fx.read("Tests/AppTests.swift") == "// now")
        try fx.snapshots.restoreLatest()
        #expect(try fx.read("Tests/AppTests.swift") == "// now")
    }

    @Test func aRestoreThatChangedTheTestsCanItselfBeUndone() throws {
        let fx = try Fixture()
        let id = try fx.snapshots.takeNext(kind: .manual, label: "no tests")
        try fx.write("Tests/AppTests.swift", "// work")
        let result = try fx.snapshots.restore(id: id)
        #expect(try fx.testFiles.isEmpty)
        _ = try fx.snapshots.restore(id: #require(result.beforeRestoreID))
        #expect(try fx.read("Tests/AppTests.swift") == "// work")
    }

    @Test func aRestoreKeepsEverythingInTheFolderNotOnlySwiftFiles() throws {
        let fx = try Fixture()
        try fx.put("Fixtures/a/data.json", "{}")
        let id = try fx.snapshots.takeNext(kind: .manual, label: "c")
        try fx.removeTests()
        _ = try fx.snapshots.restore(id: id)
        #expect(fx.text("Fixtures/a/data.json") == "{}")
    }

    @Test func changedTestsCountAsDifferences() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// a")
        try fx.write("Tests/GoneTests.swift", "// b")
        let id = try fx.snapshots.takeNext(kind: .manual, label: "c")
        #expect(try fx.snapshots.diffCount(id: id) == 0)
        try fx.write("Tests/AppTests.swift", "// changed")
        try fx.write("Tests/NewTests.swift", "// new")
        try fx.store.delete(path: "Tests/GoneTests.swift", in: fx.project.id)
        #expect(try fx.snapshots.diffCount(id: id) == 3)
    }

    @Test func aFolderWrittenElsewhereCarriesTheTests() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// then")
        let folder = fx.store.root.appendingPathComponent("history/1")
        try fx.snapshots.write(to: folder)
        #expect(AgentSnapshotStore.isComplete(folder))
        try fx.write("Tests/AppTests.swift", "// now")
        try fx.snapshots.restoreExactly(from: folder)
        #expect(try fx.read("Tests/AppTests.swift") == "// then")
    }

    /// A self-editing app writes its own folder; it says nothing about tests, so they stay.
    @Test func aFolderMadeFromSourcesAloneLeavesTheTestsAlone() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// mine")
        let folder = fx.store.root.appendingPathComponent("made")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in try AgentSnapshotStore.folderFiles(sources: [("App.swift", Data("// app".utf8))], build: .default, date: Date()) {
            try file.data.write(to: folder.appendingPathComponent(file.name))
        }
        try fx.snapshots.restoreExactly(from: folder)
        #expect(try fx.read("Tests/AppTests.swift") == "// mine")
    }

    @Test func aCheckpointMissingATestItRecordedIsDamagedAndChangesNothing() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// then")
        let folder = fx.store.root.appendingPathComponent("history/1")
        try fx.snapshots.write(to: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Tests/AppTests.swift"))
        try fx.write("Tests/AppTests.swift", "// now")
        try fx.store.write(file: "ContentView.swift", contents: "// now", in: fx.project.id)
        #expect(!AgentSnapshotStore.isComplete(folder))
        #expect(throws: AgentSnapshotError.self) { try fx.snapshots.restoreExactly(from: folder) }
        #expect(try fx.read("Tests/AppTests.swift") == "// now")
        #expect(try fx.read("ContentView.swift") == "// now")
    }

    @Test(arguments: ["a link in Tests/", "Tests/ is a link", "Tests is a file"])
    func aLinkOrAnOddEntryIsRefusedInsteadOfHalfKept(state: String) throws {
        let fx = try Fixture()
        let outside = fx.store.root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside.appendingPathComponent("Secret.swift"))
        switch state {
        case "a link in Tests/":
            try fx.write("Tests/AppTests.swift", "// mine")
            try FileManager.default.createSymbolicLink(at: fx.testsFolder.appendingPathComponent("L.swift"),
                                                       withDestinationURL: outside.appendingPathComponent("Secret.swift"))
        case "Tests/ is a link": try FileManager.default.createSymbolicLink(at: fx.testsFolder, withDestinationURL: outside)
        default: try Data("x".utf8).write(to: fx.testsFolder)
        }
        #expect(throws: AgentSnapshotError.self) { try fx.snapshots.takeNext(kind: .manual, label: "c") }
        #expect(fx.snapshots.list().isEmpty)
    }

    @Test func aLinkPutWhereTheTestsGoStopsTheRestoreBeforeAnythingChanges() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// then")
        try fx.snapshots.take(n: 0)
        let outside = fx.store.root.appendingPathComponent("outside")
        try fx.removeTests()
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fx.testsFolder, withDestinationURL: outside)
        try fx.store.write(file: "ContentView.swift", contents: "// now", in: fx.project.id)
        #expect(throws: AgentSnapshotError.self) { try fx.snapshots.restoreExactly(id: 0) }
        #expect(try fx.read("ContentView.swift") == "// now")
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(try fx.leftovers().isEmpty)
    }

    /// The restore takes a checkpoint first; when that fails, what it had staged must not stay in the project.
    @Test func aRestoreThatCannotTakeItsOwnCheckpointLeavesNothingBehind() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// then")
        let id = try fx.snapshots.takeNext(kind: .manual, label: "c")
        try FileManager.default.createSymbolicLink(at: fx.testsFolder.appendingPathComponent("L.swift"),
                                                   withDestinationURL: fx.store.root)
        #expect(throws: AgentSnapshotError.self) { try fx.snapshots.restore(id: id) }
        #expect(try fx.leftovers().isEmpty)
    }

    @Test func aRestoreCutShortCanBeRunAgain() throws {
        let fx = try Fixture()
        try fx.write("Tests/AppTests.swift", "// then")
        try fx.snapshots.take(n: 0)
        try fx.write("Tests/AppTests.swift", "// now")
        var stopping = fx.snapshots
        stopping.afterSourcesApplied = { throw CancellationError() }
        #expect(throws: CancellationError.self) { try stopping.restoreExactly(id: 0) }
        try fx.snapshots.restoreExactly(id: 0)
        #expect(try fx.read("Tests/AppTests.swift") == "// then")
        #expect(try fx.leftovers().isEmpty)
    }
}

@Suite struct TestsFolderUndoTests {
    @Test func undoTakesBackTheTestsTheAgentWroteChangedAndDeleted() throws {
        let fx = try Fixture()
        try fx.write("Tests/KeptTests.swift", "// before")
        try fx.write("Tests/GoneTests.swift", "// before")
        try fx.snapshots.take(n: 0)
        try fx.write("Tests/KeptTests.swift", "// agent")
        try fx.write("Tests/NewTests.swift", "// agent")
        try fx.store.delete(path: "Tests/GoneTests.swift", in: fx.project.id)
        try fx.snapshots.restoreLatest()
        #expect(try fx.testFiles == ["Tests/GoneTests.swift", "Tests/KeptTests.swift"])
        #expect(try fx.read("Tests/KeptTests.swift") == "// before")
        #expect(try fx.leftovers().isEmpty)
    }

    @Test func undoRemovesTheFolderTheAgentCreated() throws {
        let fx = try Fixture()
        try fx.snapshots.take(n: 0)
        try fx.write("Tests/NewTests.swift", "// agent")
        try fx.snapshots.restoreLatest()
        #expect(!fx.hasTestsFolder)
    }

    /// Undo leaves no checkpoint behind, so what the agent's tools can't write in `Tests/` isn't its to take back.
    @Test func undoKeepsWhatTheUserPutInTestsThatTheAgentCannotEdit() throws {
        let fx = try Fixture()
        try fx.put("old.json", "then")
        try fx.snapshots.take(n: 0)
        try fx.write("Tests/NewTests.swift", "// agent")
        try fx.put("old.json", "now")
        try fx.put("Fixtures/data.json", "added")
        try fx.put("Fixtures/Helper.swift", "// added")
        try fx.snapshots.restoreLatest()
        #expect(try fx.testFiles.isEmpty)
        #expect(fx.text("old.json") == "now")
        #expect(fx.text("Fixtures/data.json") == "added")
        #expect(fx.text("Fixtures/Helper.swift") == "// added")
    }
}
