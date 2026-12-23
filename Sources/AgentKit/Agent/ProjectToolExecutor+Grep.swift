import Foundation

extension ProjectToolExecutor {
    /// Text assets over this size are skipped: a search shouldn't read a huge data file.
    static let grepMaxAssetBytes = 1_048_576

    /// Runs the search on its own detached task so a slow pattern never occupies the caller's actor (the main actor,
    /// when an agent request drives the UI). Cancelling the caller cancels the search, and a caller that
    /// is already cancelled gets none.
    /// `willSearch` runs on the search's task just before it reads anything, so a test can cancel a search under way.
    func grep(_ query: GrepQuery, willSearch: @escaping @Sendable () -> Void = {}) async throws -> ToolOutcome {
        if Task.isCancelled { return ToolOutcome(text: GrepFiles.cancelledMessage, isError: true) }
        let work = Task.detached(priority: .userInitiated) {
            willSearch()
            return try searchProject(query)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private func searchProject(_ query: GrepQuery) throws -> ToolOutcome {
        try checkRootSearch(query.file)
        let swiftFiles = try store.load(projectID).fileOrder.compactMap { name in
            (try? store.read(file: name, in: projectID)).map { GrepSource(name: name, text: $0) }
        }
        let textAssets = assets.list().filter { $0.kind.isText && $0.bytes <= Self.grepMaxAssetBytes }.compactMap { asset in
            (try? assets.read(name: asset.name, limit: Self.grepMaxAssetBytes))
                .flatMap { String(data: $0, encoding: .utf8) }
                .map { GrepSource(name: asset.name, text: $0) }
        }
        switch GrepFiles.search(query, in: swiftFiles + rootGrepSources() + textAssets) {
        case .failure(let error): return ToolOutcome(text: error.message, isError: true)
        case .success(let result): return ToolOutcome(text: result.render(), isError: false)
        }
    }
}
