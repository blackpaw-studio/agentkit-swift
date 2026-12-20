import AgentKit
import AgentKitUI
import Foundation
import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#endif

// A host built the way a real one is, in Swift 6 language mode: its own store, builder and `AgentChat`, both slots
// filled, the chat list and the model picker off, and no enclosing NavigationStack. Any strict-concurrency problem in
// AgentKit's public API or in AgentKitUI's fails or warns here.

private struct HostBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

/// A host that implements nothing: every member has a default.
private final class Host: AgentChatHost {}

@MainActor
private struct HostedChat {
    let model: AgentChatViewModel
    let host: Host

    init() throws {
        let host = Host()
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Host-\(UUID().uuidString)"))
        let project = try store.create(name: "Host")
        let backend = ScriptedBackend([])
        // The chat's streaming callback reaches the model once it exists, the way a real host wires it.
        let relay = DeltaRelay()
        let chat = AgentChat(store: store, projectID: project.id, builder: HostBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend }, clock: { Date(timeIntervalSince1970: 0) },
                             onDelta: { relay.model?.receive($0) }, persist: { _ in },
                             prefix: { AgentPrefix(system: "", tools: []) })
        model = AgentChatViewModel(chat: chat, host: host, store: store, projectID: project.id)
        relay.model = model
        self.host = host
    }

    /// Both slots filled, the chat list and the model picker off, nothing wrapped around it.
    var view: some View {
        AgentChatView(model: model, features: [.networkApproval]) {
            ToolbarItem(placement: .cancellationAction) { Button("Close") {} }
            ToolbarItem(placement: .primaryAction) { Button("Revert") {} }
        } status: {
            Text("Building…")
        }
    }
}

private final class DeltaRelay: @unchecked Sendable {
    @MainActor weak var model: AgentChatViewModel?
}

@MainActor @Suite struct HostCompileTests {
    @Test func aHostBuildsItsOwnChatAndTheViewWithBothSlots() throws {
        let hosted = try HostedChat()
        _ = hosted.view
        #expect(hosted.model.chat.thread == nil)
    }

    @Test func theDefaultSlotsCompileWithoutTheHostPassingAnything() throws {
        let hosted = try HostedChat()
        _ = AgentChatView(model: hosted.model)
        _ = AgentChatView(model: hosted.model) { ToolbarItem(placement: .cancellationAction) { Button("Close") {} } }
        _ = AgentChatView(model: hosted.model) { Text("status") }
    }

    #if canImport(UIKit)
    @Test func theChatShowsInABareHostingControllerAndAppliesItsFeatures() async throws {
        let hosted = try HostedChat()
        let controller = UIHostingController(rootView: hosted.view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        for _ in 0..<200 where hosted.model.features == .all { await Task.yield() }

        // On appear the view hands its feature set to the model: no chat list, no model picker.
        #expect(hosted.model.features == [.networkApproval])
        #expect(!hosted.model.showsModelPicker)
        window.isHidden = true
    }
    #endif
}
