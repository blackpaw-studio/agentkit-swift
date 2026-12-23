import Testing
import Foundation
@testable import AgentKit

private struct NoBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

private func makeExecutor() throws -> (ProjectToolExecutor, ProjectStore, Project) {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("GrepExec-\(UUID().uuidString)"))
    let project = try store.create(name: "G", isAutomaticName: false)
    return (ProjectToolExecutor(store: store, projectID: project.id, builder: NoBuilder(), isKnownSymbol: { _ in true }), store, project)
}

private func call(_ pattern: String, file: String? = nil) -> ToolCall {
    .grepFiles(GrepQuery(pattern: pattern, file: file, isRegex: false, maxResults: 50))
}

@Suite struct GrepFilesExecutorTests {
    @Test func findsASymbolAcrossTwoSwiftFiles() async throws {
        let (exec, store, project) = try makeExecutor()
        _ = try store.addFile(project.id, name: "Model.swift", contents: "struct Counter {}\n")
        _ = try store.addFile(project.id, name: "Extra.swift", contents: "let c = Counter()\n")
        let out = await exec.run(call("Counter"))
        #expect(!out.isError)
        #expect(out.text.contains("Model.swift:1: struct Counter {}"))
        #expect(out.text.contains("Extra.swift:1: let c = Counter()"))
    }

    @Test func findsTextInAJSONAssetButSkipsBinaryAssets() async throws {
        let (exec, store, project) = try makeExecutor()
        let assets = store.assetStore(for: project.id)
        try assets.write(name: "deck.json", data: Data(#"{"title":"needle"}"#.utf8))
        try assets.write(name: "pic.png", data: Data("needle".utf8))
        let out = await exec.run(call("needle"))
        #expect(out.text == #"deck.json:1: {"title":"needle"}"#)
    }

    @Test func showsThePathOfANestedAsset() async throws {
        let (exec, store, project) = try makeExecutor()
        try store.assetStore(for: project.id).write(name: "Decks/deck.json", data: Data(#"{"title":"needle"}"#.utf8))
        let out = await exec.run(call("needle", file: "Decks/deck.json"))
        #expect(out.text == #"Decks/deck.json:1: {"title":"needle"}"#)
    }

    @Test func outputMatchesTheRenderer() async throws {
        let (exec, store, project) = try makeExecutor()
        let body = try store.read(file: "ContentView.swift", in: project.id)
        let expected = try GrepFiles.search(GrepQuery(pattern: "View", file: nil, isRegex: false, maxResults: 50),
                                            in: [GrepSource(name: "App.swift", text: try store.read(file: "App.swift", in: project.id)),
                                                 GrepSource(name: "ContentView.swift", text: body)]).get().render()
        #expect(await exec.run(call("View")).text == expected)
    }

    @Test func anUnknownFileIsAnErrorResult() async throws {
        let (exec, _, _) = try makeExecutor()
        let out = await exec.run(call("x", file: "Nope.swift"))
        #expect(out.isError)
    }

    @Test func aSearchChangesNothing() async throws {
        let (exec, _, _) = try makeExecutor()
        #expect(await exec.run(call("View")).effect == .none)
    }

    /// The task cancels itself first, so no scheduling can let a search win. The unknown file would be an error of its
    /// own if anything searched.
    @Test func aRunAlreadyCancelledReturnsTheCancelledResultWithoutSearching() async throws {
        let (exec, _, _) = try makeExecutor()
        let out = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await exec.run(call("x", file: "Nope.swift"))
        }.value
        #expect(out.isError)
        #expect(out.text == GrepFiles.cancelledMessage)
    }

    @Test func cancellingTheRunStopsASearchUnderWayWithAnErrorResult() async throws {
        let (exec, _, _) = try makeExecutor()
        let (started, didStart) = AsyncStream.makeStream(of: Void.self)
        let resume = DispatchSemaphore(value: 0)
        let task = Task {
            try await exec.grep(GrepQuery(pattern: "View", file: nil, isRegex: false, maxResults: 50)) {
                didStart.yield()
                resume.wait()
            }
        }
        for await _ in started { break }
        task.cancel() // reaches the search's task before it returns
        resume.signal()
        let out = try await task.value
        #expect(out.isError)
        #expect(out.text == GrepFiles.cancelledMessage)
    }
}
