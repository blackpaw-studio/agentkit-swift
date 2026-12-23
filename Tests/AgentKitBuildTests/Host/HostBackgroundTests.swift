import AgentActivityModel
import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// What an agent request leaves with the system goes by the host's names.
@MainActor @Suite final class HostBackgroundTests {
    private final class Handle: ContinuedTaskHandle {
        func setProgress(completed: Int, total: Int) {}
        func update(title: String, subtitle: String) {}
        func complete(success: Bool) {}
    }

    /// The system, as the coordinator sees it. The app can be sent to the background.
    private final class System: ContinuedProcessingScheduling, AgentActivityPresenting, AgentNotifying, AppLifecycleObserving {
        var isForeground = true
        private(set) var taskIDs: [String] = []
        private(set) var posts: [AgentNotification] = []

        func submit(id: String, title: String, subtitle: String,
                    onExpire: @escaping @MainActor () -> Void) async throws -> any ContinuedTaskHandle {
            taskIDs.append(id)
            return Handle()
        }

        func start(_ attributes: AgentActivityAttributes, state: AgentActivityState) -> Bool { false }
        func update(_ state: AgentActivityState) {}
        func end(_ state: AgentActivityState, dismissal: ActivityDismissal) {}
        func requestAuthorization() {}
        func post(_ notification: AgentNotification) { posts.append(notification) }
    }

    private let project = UUID()
    private let system = System()
    private let suite = "HostBackgroundTests.\(UUID().uuidString)"

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    private func coordinator(_ host: BuildHost, bundleIdentifier: String?) throws -> AgentBackgroundCoordinator {
        let defaults = try #require(UserDefaults(suiteName: suite))
        return AgentBackgroundCoordinator(
            projectID: project, projectName: "Habits", symbol: "star", tintHex: "#FF9500", host: host,
            scheduler: system, presenter: system, notifier: system, lifecycle: system, defaults: defaults,
            submissionCounter: AgentSubmissionCounter(), schedule: { _, _ in {} }, bundleIdentifier: bundleIdentifier,
            cancelRequest: { _ in })
    }

    @Test(arguments: [(BuildHost.appwright, "studio.blackpaw.appwright.agent."), (.sample, "com.example.sample.agent.")])
    func anUnknownBundleIDFallsBackToTheHostsPrefix(_ host: BuildHost, _ prefix: String) async throws {
        await (try coordinator(host, bundleIdentifier: nil)).requestStarted()
        #expect(system.taskIDs == ["\(prefix)\(project.uuidString.lowercased()).1"])
    }

    /// A store that re-signs an app changes its bundle ID, so the running one wins over anything the host states.
    @Test func aKnownBundleIDComesBeforeTheHostsPrefix() async throws {
        await (try coordinator(.sample, bundleIdentifier: "com.example.sample.ABCDE12345")).requestStarted()
        #expect(system.taskIDs == ["com.example.sample.ABCDE12345.agent.\(project.uuidString.lowercased()).1"])
    }

    @Test(arguments: [(BuildHost.appwright, "appwright://agent/"), (.sample, "samplehost://chat/")])
    func anAgentNotificationOpensTheHost(_ host: BuildHost, _ link: String) async throws {
        let coordinator = try coordinator(host, bundleIdentifier: nil)
        await coordinator.requestStarted()
        system.isForeground = false
        // Away, so this posts before it waits; cancelled, it has nothing left to wait for.
        let waiting = Task { try await coordinator.waitUntilReady(for: .run) }
        for _ in 0..<10_000 where system.posts.isEmpty { await Task.yield() }
        waiting.cancel()
        _ = await waiting.result
        #expect(system.posts.map(\.deepLink.absoluteString) == [link + project.uuidString])
    }
}
