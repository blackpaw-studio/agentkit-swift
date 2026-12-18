import Foundation

/// The step before an edit's compile: getting back the packages it needs. Cancel, or leaving the app, stops it, and nothing is
/// compiled after that.
public actor PackageFetch {
    private let fetch: @Sendable (UUID) async throws -> Void
    private var running: Task<Void, any Error>?
    private var isStopped = false

    public init(_ fetch: @escaping @Sendable (UUID) async throws -> Void) { self.fetch = fetch }

    /// For the start of an edit, or of its repair.
    public func reset() { isStopped = false }

    public func stop() {
        isStopped = true
        running?.cancel()
    }

    /// Throws `CancellationError` once it has been stopped.
    public func checkNotStopped() throws { if isStopped { throw CancellationError() } }

    /// Throws what the fetch throws, or `CancellationError` when it was stopped: before, during or at the end of it.
    public func run(for project: UUID) async throws {
        try checkNotStopped()
        let task = Task { [fetch] in try await fetch(project) }
        running = task
        defer { running = nil }
        let result = await task.result
        try checkNotStopped()   // a download that is cut off may call it a lost connection
        try result.get()
    }
}
