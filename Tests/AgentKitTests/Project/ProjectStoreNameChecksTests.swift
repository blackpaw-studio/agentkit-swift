import Testing
import Foundation
@testable import AgentKit

private func makeStore() throws -> (ProjectStore, Project) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("NameChecks-\(UUID().uuidString)")
    let store = ProjectStore(root: root)
    return (store, try store.create(name: "Names", files: [("App.swift", "app"), ("View.swift", "view")]))
}

/// Every entry of the project folder with its bytes, to show a refused call wrote nothing.
private func contents(of store: ProjectStore, _ id: UUID) throws -> [String: Data] {
    let dir = store.directory(id)
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: dir.appendingPathComponent($0))) })
}

@Suite struct ProjectStoreNameChecksTests {
    /// The pairs `caseInsensitiveCompare` calls the same: case, composed or decomposed accents, and letters outside
    /// ASCII that fold to ASCII (Kelvin sign, long s, sharp s, ligature).
    @Test(arguments: [("Item.swift", "ITEM.swift"), ("\u{E9}.swift", "e\u{301}.swift"), ("\u{C9}.swift", "e\u{301}.swift"),
                      ("k.swift", "\u{212A}.swift"), ("\u{212A}.swift", "k.swift"), ("s.swift", "\u{17F}.swift"),
                      ("ss.swift", "\u{DF}.swift"), ("\u{FB01}.swift", "FI.swift"), ("\u{3C2}.swift", "\u{3A3}.swift")])
    func aDuplicateIsRefusedUnderTheLaterNameAndNothingIsWritten(first: String, second: String) throws {
        let (store, project) = try makeStore()
        let before = try contents(of: store, project.id)
        #expect(throws: ProjectStoreError.duplicateFileName(second)) {
            try store.replaceSources(of: project.id, with: [("App.swift", "changed"), (first, "1"), (second, "2")])
        }
        #expect(try contents(of: store, project.id) == before)
    }

    @Test func theFirstBadNameIsTheOneReported() throws {
        let (store, project) = try makeStore()
        #expect(throws: ProjectStoreError.duplicateFileName("a.swift")) {
            try store.replaceSources(of: project.id, with: [("A.swift", ""), ("a.swift", ""), ("x.txt", "")])
        }
        #expect(throws: ProjectStoreError.invalidFileName("x.txt")) {
            try store.replaceSources(of: project.id, with: [("A.swift", ""), ("x.txt", ""), ("a.swift", "")])
        }
    }

    @Test func differentNamesThatOnlyLookAlikeAreAllKept() throws {
        let (store, project) = try makeStore()
        let names = ["i.swift", "\u{131}.swift", "e.swift", "\u{E9}.swift", "a.swift", "\u{FF41}.swift"]
        let updated = try store.replaceSources(of: project.id, with: names.map { ($0, $0) })
        #expect(updated.fileOrder == names)
        for name in names { #expect(try store.read(file: name, in: project.id) == name) }
    }

    @Test func theGivenOrderIsKeptAndUnlistedFilesAreRemoved() throws {
        let (store, project) = try makeStore()
        let updated = try store.replaceSources(of: project.id, with: [("Z.swift", "z"), ("app.swift", "a"), ("B.swift", "b")])
        #expect(updated.fileOrder == ["Z.swift", "app.swift", "B.swift"])
        #expect(Set(try contents(of: store, project.id).keys) == ["Z.swift", "app.swift", "B.swift", "project.json"])
    }

    @Test func loadKeepsTheSavedOrderDropsMissingFilesAndAppendsNewOnesSorted() throws {
        let (store, project) = try makeStore()
        let dir = store.directory(project.id)
        _ = try store.replaceSources(of: project.id, with: [("C.swift", ""), ("A.swift", ""), ("B.swift", "")])
        try FileManager.default.removeItem(at: dir.appendingPathComponent("A.swift"))
        for name in ["z.swift", "D.swift"] { try Data().write(to: dir.appendingPathComponent(name)) }
        #expect(try store.load(project.id).fileOrder == ["C.swift", "B.swift", "D.swift", "z.swift"])
    }

    @Test func aCheckpointListingADuplicateIsCorrupt() throws {
        let (store, project) = try makeStore()
        let snapshots = AgentSnapshotStore(store: store, projectID: project.id)
        let id = try snapshots.takeNext(kind: .manual, label: "")
        let folder = store.directory(project.id).appendingPathComponent("saved")
        try snapshots.write(to: folder)
        try JSONEncoder().encode(["App.swift", "app.swift"])
            .write(to: folder.appendingPathComponent(AgentSnapshotStore.orderFileName))
        #expect(throws: ProjectStoreError.duplicateFileName("app.swift")) { try snapshots.sourceFiles(in: folder) }
        #expect(throws: AgentSnapshotError.self) { try snapshots.restoreExactly(from: folder) }
        #expect(try snapshots.diffCount(id: id) == 0)
    }

    /// Comparing each name with all the earlier ones took about 17 s for this many. Validation runs before the project
    /// is touched, so no files are needed.
    @Test func checkingThousandsOfNamesIsQuick() throws {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("unused"))
        let sources = (0..<10_000).map { (name: "File\($0).swift", contents: "") } + [(name: "file0.swift", contents: "")]
        let elapsed = ContinuousClock().measure {
            #expect(throws: ProjectStoreError.duplicateFileName("file0.swift")) {
                try store.replaceSources(of: UUID(), with: sources)
            }
        }
        #expect(elapsed < .seconds(5), "took \(elapsed)")
    }
}
