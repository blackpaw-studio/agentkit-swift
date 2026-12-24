import Testing
import Foundation
@testable import AgentKit

/// Undo and the app's own Swift files that a policy keeps the agent from changing. Whatever changed in one is the user's
/// work, and Undo leaves no copy of what it replaces.
private struct Fixture {
    static let policy = ToolPolicy(readOnlyPathPrefixes: ["Locked"])

    let store: ProjectStore
    let project: Project
    let snapshots: AgentSnapshotStore

    /// A checkpoint of `App.swift`, `Locked.swift` and `View.swift`, in that order.
    init() throws {
        store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("ProtectedUndoTests-\(UUID().uuidString)"))
        project = try store.create(name: "T")
        try store.replaceSources(of: project.id, with: [("App.swift", "// app"), ("Locked.swift", "// then"), ("View.swift", "// view")])
        snapshots = AgentSnapshotStore(store: store, projectID: project.id)
        try snapshots.take(n: 0)
    }

    var order: [String] { get throws { try store.load(project.id).fileOrder } }
    func url(_ name: String) -> URL { store.directory(project.id).appendingPathComponent(name) }
    func put(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: url(name)) }
    func remove(_ name: String) throws { try FileManager.default.removeItem(at: url(name)) }
    func text(_ name: String) -> String? { try? String(contentsOf: url(name), encoding: .utf8) }
}

@Suite struct ProtectedSourceUndoTests {
    @Test func aProtectedFileTheUserEditedKeepsTheEdit() throws {
        let fx = try Fixture()
        try fx.put("App.swift", "// agent")
        try fx.put("Locked.swift", "// user")
        #expect(try fx.snapshots.restoreLatest(policy: Fixture.policy) == ["App.swift", "Locked.swift", "View.swift"])
        #expect(fx.text("App.swift") == "// app")
        #expect(fx.text("Locked.swift") == "// user")
    }

    @Test func aProtectedFileTheUserAddedStaysAndTheAgentsGoes() throws {
        let fx = try Fixture()
        try fx.put("Extra.swift", "// agent")
        try fx.put("LockedToo.swift", "// user")
        #expect(try fx.snapshots.restoreLatest(policy: Fixture.policy) == fx.order)
        #expect(try fx.order == ["App.swift", "Locked.swift", "View.swift", "LockedToo.swift"])
        #expect(fx.text("LockedToo.swift") == "// user")
        #expect(fx.text("Extra.swift") == nil)
    }

    @Test func aProtectedFileTheUserDeletedStaysDeletedAndTheAgentsComesBack() throws {
        let fx = try Fixture()
        try fx.remove("Locked.swift")
        try fx.remove("View.swift")
        #expect(try fx.snapshots.restoreLatest(policy: Fixture.policy) == ["App.swift", "View.swift"])
        #expect(try fx.order == ["App.swift", "View.swift"])
        #expect(fx.text("Locked.swift") == nil)
        #expect(fx.text("View.swift") == "// view")
    }

    /// Nothing on disk says what was protected when the checkpoint was taken, so today's policy decides. A file it
    /// protects stays, even one the agent could change then: keeping too much loses nobody's work.
    @Test func aFileProtectedSinceTheCheckpointStaysAsItIs() throws {
        let fx = try Fixture()
        try fx.put("View.swift", "// agent, then user")
        try fx.snapshots.restoreLatest(policy: ToolPolicy(readOnlyPathPrefixes: ["View"]))
        #expect(fx.text("View.swift") == "// agent, then user")
    }

    /// The other way round, the file is one the agent can change, and the question before Undo says that hand edits to
    /// those are lost.
    @Test func aFileNoLongerProtectedGoesBackLikeAnyOther() throws {
        let fx = try Fixture()
        try fx.put("Locked.swift", "// now")
        try fx.snapshots.restoreLatest(policy: .default)
        #expect(fx.text("Locked.swift") == "// then")
    }

    /// `Locked.swift` was renamed from `locked.swift`, which isn't protected. Bringing the old name back would replace it
    /// on a volume that ignores case, and be a second file of the same name on one that doesn't.
    @Test func aFileKeptUnderTheSameNameInAnotherCaseIsNotReplaced() throws {
        let fx = try Fixture()
        try fx.store.replaceSources(of: fx.project.id, with: [("App.swift", "// app"), ("locked.swift", "// then")])
        try fx.snapshots.take(n: 1)
        try fx.store.replaceSources(of: fx.project.id, with: [("App.swift", "// agent"), ("Locked.swift", "// user")])
        #expect(try fx.snapshots.restoreLatest(policy: Fixture.policy) == ["App.swift", "Locked.swift"])
        #expect(fx.text("App.swift") == "// app")
        #expect(fx.text("Locked.swift") == "// user")
    }

    /// A file that isn't text can't be rewritten from a string, so a protected one must not be read at all.
    @Test func aProtectedFileIsLeftByteForByte() throws {
        let fx = try Fixture()
        let bytes = Data([0x2F, 0x2F, 0xFF, 0xFE])
        try bytes.write(to: fx.url("Locked.swift"))
        try fx.snapshots.restoreLatest(policy: Fixture.policy)
        #expect(try Data(contentsOf: fx.url("Locked.swift")) == bytes)
    }

    @Test(arguments: ["restore", "restoreExactly", "rollBack"])
    func everyOtherRestoreStillPutsAProtectedFileBack(way: String) throws {
        let fx = try Fixture()
        try fx.put("Locked.swift", "// user")
        try fx.put("LockedToo.swift", "// user")
        switch way {
        case "restore": _ = try fx.snapshots.restore(id: 0)
        case "restoreExactly": try fx.snapshots.restoreExactly(id: 0)
        default: try fx.snapshots.rollBack(to: 0)
        }
        #expect(fx.text("Locked.swift") == "// then")
        #expect(try fx.order == ["App.swift", "Locked.swift", "View.swift"])
    }

    /// The oldest checkpoints hold the sources and `order.json` only.
    @Test func aCheckpointFromBeforeMetaIsUndoneTheSameWay() throws {
        let fx = try Fixture()
        let folder = fx.url("agent/snapshots/0")
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !name.hasSuffix(".swift") && name != "order.json" {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        try fx.put("App.swift", "// agent")
        try fx.put("Locked.swift", "// user")
        try fx.snapshots.restoreLatest(policy: Fixture.policy)
        #expect(fx.text("App.swift") == "// app")
        #expect(fx.text("Locked.swift") == "// user")
    }
}
