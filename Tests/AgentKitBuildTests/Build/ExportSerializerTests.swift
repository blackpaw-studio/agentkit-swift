import Testing
import Foundation
@testable import AgentKitBuild

/// These tests hold the first job until the others are queued, so nothing depends on how fast the machine is. A job
/// blocks a thread of the shared pool while it is held. That can't get in the way of its release, because the steps
/// run on a thread of their own and the calls to `run` on a queue of their own.
@Suite struct ExportSerializerTests {
    @available(macOS 15, iOS 18, *)
    @Test func jobsNeverOverlapAndRunInSubmissionOrder() async throws {
        let line = Line()
        try await onItsOwnThread {
            let release = Signal()
            defer { release.send() }
            let first = try line.submitAndHold("a", until: release)
            let others = [try line.submit("b"), try line.submit("c")]
            release.send()
            for call in [first] + others { try call.finished.wait(for: "every job to finish") }
        }
        #expect(line.log.maxConcurrent == 1)
        #expect(line.log.all == ["start a", "end a", "start b", "end b", "start c", "end c"])
    }

    @available(macOS 15, iOS 18, *)
    @Test func aJobCancelledWhileWaitingNeverRuns() async throws {
        let line = Line()
        try await onItsOwnThread {
            let release = Signal()
            defer { release.send() }
            let first = try line.submitAndHold("first", until: release)
            let second = try line.submit("second")
            second.task.cancel()
            release.send()
            for call in [first, second] { try call.finished.wait(for: "both calls to return") }
        }
        #expect(line.log.all == ["start first", "end first"])
        #expect(line.log.outcomes == ["first": "returned", "second": "cancelled"])
    }

    @Test func aFailingJobDoesNotBlockTheNext() async throws {
        struct Boom: Error {}
        let serializer = ExportSerializer()
        await #expect(throws: Boom.self) { try await serializer.run { throw Boom() } }
        let value = try await serializer.run { 42 }
        #expect(value == 42)
    }
}

private struct NeverHappened: Error { let what: String }

/// Something one thread waits for and another announces.
private final class Signal: Sendable {
    /// Only a test that has already failed waits this long.
    static let limit: TimeInterval = 30
    private let semaphore = DispatchSemaphore(value: 0)

    func send() { semaphore.signal() }
    func arrives(within seconds: TimeInterval) -> Bool { semaphore.wait(timeout: .now() + seconds) == .success }
    func wait(for what: String) throws { guard arrives(within: Self.limit) else { throw NeverHappened(what: what) } }
}

/// Runs steps that block, while the test itself only suspends.
private func onItsOwnThread(_ steps: @escaping @Sendable () throws -> Void) async throws {
    try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread { continuation.resume(with: Result(catching: steps)) }
    }
}

/// What the jobs did, and how each call to `run` ended.
private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []
    private var running = 0
    private var highest = 0
    private var ends: [String: String] = [:]

    func begin(_ name: String) { lock.withLock { events.append("start \(name)"); running += 1; highest = max(highest, running) } }
    func end(_ name: String) { lock.withLock { running -= 1; events.append("end \(name)") } }
    func call(_ name: String, _ outcome: String) { lock.withLock { ends[name] = outcome } }
    var all: [String] { lock.withLock { events } }
    var maxConcurrent: Int { lock.withLock { highest } }
    var outcomes: [String: String] { lock.withLock { ends } }
}

/// Where the calls to `run` execute, up to the point where they wait for their job.
@available(macOS 15, iOS 18, *)
private final class Callers: TaskExecutor {
    private let queue = DispatchQueue(label: "ExportSerializerTests.callers")
    private let unfinished = DispatchGroup()

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        unfinished.enter()
        queue.async {
            job.runSynchronously(on: self.asUnownedTaskExecutor())
            self.unfinished.leave()
        }
    }

    /// Returns once every call has either finished or is waiting for its job, so the serializer has it in line.
    func waitUntilIdle() throws {
        guard unfinished.wait(timeout: .now() + Signal.limit) == .success else { throw NeverHappened(what: "the calls to be queued") }
    }
}

/// A serializer and the calls made to it, one after another.
@available(macOS 15, iOS 18, *)
private final class Line: Sendable {
    struct Call { let task: Task<Void, Never>; let finished: Signal }

    let log = Log()
    private let serializer = ExportSerializer()
    private let callers = Callers()

    /// Submits a job and waits until it runs. It ends once `release` is sent.
    func submitAndHold(_ name: String, until release: Signal) throws -> Call {
        let started = Signal()
        let call = try submit(name) { started.send(); try release.wait(for: "the release of \(name)") }
        try started.wait(for: "\(name) to start")
        return call
    }

    /// Submits a job and waits until it is in line.
    func submit(_ name: String, _ work: @escaping @Sendable () throws -> Void = {}) throws -> Call {
        let finished = Signal()
        let task = Task(executorPreference: callers, priority: .medium) { [log, serializer] in
            do {
                try await serializer.run { log.begin(name); defer { log.end(name) }; try work() }
                log.call(name, "returned")
            } catch {
                log.call(name, error is CancellationError ? "cancelled" : "failed: \(error)")
            }
            finished.send()
        }
        try callers.waitUntilIdle()
        letTheSharedPoolRun()
        return Call(task: task, finished: finished)
    }

    /// Gives a job that should be waiting the chance to run, so that a serializer that doesn't hold it back is caught.
    /// A busy pool may not get to this in time. That can hide a broken serializer, but never fail a working one.
    private func letTheSharedPoolRun() {
        let ran = Signal()
        Task.detached(priority: .medium) { ran.send() }
        _ = ran.arrives(within: 1)
    }
}
