import AgentKit
import AgentKitUI
import Foundation
import Testing

/// A host built the way a real one is: its own store, builder and `AgentChat`, in Swift 6 language mode. This target
/// exists so any strict-concurrency problem in AgentKit's public API, or in AgentKitUI's, fails or warns here.
private struct HostBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

@MainActor
private func makeHostChat() throws -> AgentChat {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Host-\(UUID().uuidString)"))
    let project = try store.create(name: "Host")
    let backend = ScriptedBackend([])
    return AgentChat(store: store, projectID: project.id, builder: HostBuilder(), isKnownSymbol: { _ in true },
                     backend: { _ in backend }, clock: { Date(timeIntervalSince1970: 0) }, onDelta: { _ in },
                     persist: { _ in }, prefix: { AgentPrefix(system: "", tools: []) })
}

@MainActor @Suite struct HostCompileTests {
    @Test func aHostBuildsItsOwnChat() throws {
        let chat = try makeHostChat()
        #expect(chat.thread == nil)
    }
}
