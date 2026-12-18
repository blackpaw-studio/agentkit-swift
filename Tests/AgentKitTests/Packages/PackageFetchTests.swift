import Testing
import Foundation
@testable import AgentKit

@Suite struct PackageFetchTests {
    private actor Started {
        private var waiter: CheckedContinuation<Void, Never>?, isDone = false
        func mark() { isDone = true; waiter?.resume(); waiter = nil }
        func wait() async { if !isDone { await withCheckedContinuation { waiter = $0 } } }
    }

    /// A download that has hung. Stopped, it fails the way a lost connection does.
    private func hanging(_ started: Started) -> PackageFetch {
        PackageFetch { _ in
            await started.mark()
            try? await Task.sleep(for: .seconds(5))   // only as long as this when the stop does nothing
            throw PackagePinsError.offline
        }
    }

    @Test func stoppingItEndsADownloadAndIsNotCalledALostConnection() async {
        let started = Started(), fetch = hanging(started)
        let running = Task { try await fetch.run(for: UUID()) }
        await started.wait()
        await fetch.stop()
        await #expect(throws: CancellationError.self) { try await running.value }
    }

    @Test func nothingIsCompiledAfterAStop() async throws {
        let fetch = PackageFetch { _ in }
        try await fetch.run(for: UUID())
        try await fetch.checkNotStopped()
        await fetch.stop()
        await #expect(throws: CancellationError.self) { try await fetch.checkNotStopped() }
        await #expect(throws: CancellationError.self) { try await fetch.run(for: UUID()) }
        await fetch.reset()
        try await fetch.run(for: UUID())
    }

    @Test func aRealFailureKeepsItsWords() async {
        let fetch = PackageFetch { _ in throw PackagePinsError.offline }
        await #expect(throws: PackagePinsError.offline) { try await fetch.run(for: UUID()) }
    }
}
