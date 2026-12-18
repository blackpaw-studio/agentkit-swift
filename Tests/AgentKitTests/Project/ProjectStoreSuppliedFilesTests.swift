import Foundation
import Testing
@testable import AgentKit

/// A project made from files the app supplies, a store that keeps some file names for the app, and manifests that name a
/// template this version doesn't know.
@Suite struct ProjectStoreSuppliedFilesTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("StoreSupplied-\(UUID().uuidString)")
    private var store: ProjectStore { ProjectStore(root: root) }
    private let seed: [(name: String, contents: String)] = [
        ("App.swift", "// app"), ("Keys.swift", "// keys"), ("AbacusModel.swift", "// model"),
    ]

    @Test func createWritesTheSuppliedFilesInOrderAndTheTemplateSurvivesAReload() throws {
        let project = try store.create(name: "Abacus", template: .supplied, files: seed)
        #expect(project.fileOrder == ["App.swift", "Keys.swift", "AbacusModel.swift"])
        for file in seed { #expect(try store.read(file: file.name, in: project.id) == file.contents) }
        let reloaded = try store.load(project.id)
        #expect(reloaded.template == .supplied)
        #expect(reloaded.fileOrder == project.fileOrder)
        #expect(store.list().projects.first { $0.template == .supplied }?.id == project.id)
    }

    @Test func aBadFileNameStopsTheCreateBeforeAnythingIsWritten() {
        #expect(throws: ProjectStoreError.invalidFileName("../App.swift")) {
            try store.create(name: "Abacus", template: .supplied, files: seed + [("../App.swift", "")])
        }
        #expect(throws: ProjectStoreError.duplicateFileName("app.swift")) {
            try store.create(name: "Abacus", template: .supplied, files: seed + [("app.swift", "")])
        }
        #expect(store.list().projects.isEmpty)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] == [])
    }

    @Test func aSuppliedProjectNeedsItsFiles() {
        #expect(throws: ProjectStoreError.noFiles) { try store.create(name: "Abacus", template: .supplied) }
        #expect(store.list().projects.isEmpty)
    }

    @Test func theTemplatePickerStaysTheOriginalFour() {
        #expect(ProjectTemplate.allCases == [.blank, .list, .timer, .game])
        #expect(ProjectTemplate.supplied.files.isEmpty)
    }

    @Test func existingTemplatesStillCreateTheirOwnFiles() throws {
        let project = try store.create(name: "Plain")
        #expect(project.fileOrder == ["App.swift", "ContentView.swift"])
    }

    // MARK: Reserved file names

    @Test func theDefaultStoreReservesOnlyTheTestsMain() throws {
        let project = try store.create(name: "Plain")
        _ = try store.addFile(project.id, name: "Host.swift")
        #expect(try store.load(project.id).fileOrder.contains("Host.swift"))
        #expect(throws: ProjectStoreError.invalidFileName(ProjectLayout.testMainFileName)) {
            try store.addFile(project.id, name: ProjectLayout.testMainFileName)
        }
    }

    @Test func aReservedNameIsRefusedEverywhereTheStoreTakesAName() throws {
        let reserving = ProjectStore(root: root, reservedFileNames: ["Host.swift"])
        #expect(throws: ProjectStoreError.invalidFileName("Host.swift")) {
            try reserving.create(name: "Abacus", template: .supplied, files: seed + [("Host.swift", "")])
        }
        #expect(reserving.list().projects.isEmpty)
        let project = try reserving.create(name: "Plain")
        #expect(throws: ProjectStoreError.invalidFileName("host.swift")) { try reserving.addFile(project.id, name: "host.swift") }
        #expect(throws: ProjectStoreError.invalidFileName("Host.swift")) { try reserving.write(file: "Host.swift", contents: "", in: project.id) }
        #expect(throws: ProjectStoreError.invalidFileName("Host.swift")) { try reserving.read(path: "Host.swift", in: project.id) }
        #expect(throws: ProjectStoreError.invalidFileName("Host.swift")) {
            try reserving.write(path: "Tests/Host.swift", contents: "", in: project.id)
        }
        #expect(reserving.reservedFileNames == ["Host.swift"])
    }

    /// The agent's file tools take a reserved name under `Tests/` as the plain bad name it is, not as a test file.
    @Test func theToolsTreatAReservedTestsPathAsABadName() async throws {
        let reserving = ProjectStore(root: root, reservedFileNames: ["Host.swift"])
        let project = try reserving.create(name: "Plain")
        let executor = ProjectToolExecutor(store: reserving, projectID: project.id, builder: NoBuilder(), isKnownSymbol: { _ in true })
        let read = await executor.run(.readFile(name: "Tests/Host.swift"))
        #expect(read.isError && read.text.contains("Tests/Host.swift"))
        let delete = await executor.run(.deleteFile(name: "Tests/Host.swift"))
        #expect(delete.isError && delete.text.contains("Tests/Host.swift"))
    }

    // MARK: Template names

    private func manifestTemplate(_ id: UUID) throws -> String? {
        let data = try Data(contentsOf: store.directory(id).appendingPathComponent(ProjectStore.manifestName))
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["template"] as? String
    }

    @Test func aSuppliedProjectIsSavedAsSuppliedByDefault() throws {
        let project = try store.create(name: "Abacus", template: .supplied, files: seed)
        #expect(try manifestTemplate(project.id) == "supplied")
    }

    /// An older version reads its own word back, so a project made by this one still opens there.
    @Test func aStoreCanSaveSuppliedProjectsUnderTheAppsOwnName() throws {
        let naming = ProjectStore(root: root, suppliedTemplateName: "abacus-app")
        let project = try naming.create(name: "Abacus", template: .supplied, files: seed)
        #expect(try manifestTemplate(project.id) == "abacus-app")
        #expect(try naming.load(project.id).template == .supplied)
    }

    private func renameTemplate(of id: UUID, to name: String) throws {
        let url = store.directory(id).appendingPathComponent(ProjectStore.manifestName)
        let text = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: #""template" : "supplied""#, with: #""template" : "\#(name)""#)
        try Data(text.utf8).write(to: url)
    }

    /// An imported zip or a newer build can name a template this version doesn't know: the default store refuses it.
    @Test func theDefaultStoreStillFailsOnAnUnknownTemplate() throws {
        let project = try store.create(name: "Abacus", template: .supplied, files: seed)
        try renameTemplate(of: project.id, to: "abacus-app")
        #expect(throws: DecodingError.self) { try store.load(project.id) }
        #expect(store.list().projects.isEmpty && store.list().skipped.count == 1)
    }

    /// The app's own name opens as `.supplied`, and a save writes it back, so the version that wrote it can still read it.
    @Test func aNamingStoreOpensItsOwnNameAndKeepsItOnSave() throws {
        let naming = ProjectStore(root: root, suppliedTemplateName: "abacus-app")
        let project = try store.create(name: "Abacus", template: .supplied, files: seed)
        try renameTemplate(of: project.id, to: "abacus-app")
        #expect(try naming.load(project.id).template == .supplied)
        _ = try naming.rename(project.id, to: "Renamed")
        #expect(try manifestTemplate(project.id) == "abacus-app")
    }

    @Test func aNamingStoreStillFailsOnAnyOtherUnknownTemplate() throws {
        let naming = ProjectStore(root: root, suppliedTemplateName: "abacus-app")
        let project = try store.create(name: "Abacus", template: .supplied, files: seed)
        try renameTemplate(of: project.id, to: "slide-rule")
        #expect(throws: DecodingError.self) { try naming.load(project.id) }
    }

    /// A built-in template's name would save a supplied project as that template, and the next load would open it as one.
    @Test func aSuppliedTemplateNameMustNotBeABuiltInOne() {
        for name in ["blank", "list", "timer", "game"] { #expect(!ProjectStore.isValidSuppliedTemplateName(name), "\(name)") }
        #expect(ProjectStore.isValidSuppliedTemplateName("abacus-app"))
        #expect(ProjectStore.isValidSuppliedTemplateName("supplied"), "the default name is harmless")
        #expect(!ProjectStore.isValidSuppliedTemplateName(""))
    }

    #if os(macOS)
    @Test func aStoreWithABuiltInSuppliedNameStops() async {
        await #expect(processExitsWith: .failure) {
            _ = ProjectStore(root: URL(fileURLWithPath: "/tmp/never-used"), suppliedTemplateName: "timer")
        }
    }
    #endif

    @Test func knownTemplatesAreSavedAsBefore() throws {
        let project = try store.create(name: "Timer", template: .timer)
        #expect(try manifestTemplate(project.id) == "timer")
        let old = try store.create(name: "Old", template: .blank)
        #expect(try manifestTemplate(old.id) == "blank")
    }
}

private struct NoBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}
