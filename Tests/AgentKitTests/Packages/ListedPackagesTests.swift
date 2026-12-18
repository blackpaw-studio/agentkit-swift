import Foundation
import Testing
@testable import AgentKit

/// The project's packages can be listed, but nothing can be added or removed through it.
@Suite struct ListedPackagesTests {
    @Test func itListsWhatTheManagerHas() async throws {
        let listed = ListedPackages(FakePackages(installed: [installedPackage("WordKit")]))
        #expect(try await listed.list(imports: []).map(\.name) == ["WordKit"])
    }

    @Test func addingAndRemovingAreRefusedWithoutReachingTheManager() async throws {
        let manager = FakePackages(installed: [installedPackage("WordKit")])
        let listed = ListedPackages(manager)
        await #expect(throws: PackageManagerError.self) { _ = try await listed.add(url: "https://github.com/a/b", version: nil) { _ in } }
        await #expect(throws: PackageManagerError.self) { try await listed.remove(name: "WordKit") }
        #expect(manager.added.isEmpty)
        #expect(try await manager.list(imports: []).map(\.name) == ["WordKit"])
    }
}
