import AgentKit
import AgentKitBuild
import Foundation

/// The app's names. Make one at launch and pass it to everything that asks for a `host:`.
public func makeBuildHost() throws -> BuildHost {
    try BuildHost(
        appName: "Workbench",
        linkScheme: "workbench",  // declared in the app's Info.plist
        linkHost: "agent",
        backgroundTaskFallbackPrefix: "com.example.workbench.agent.",
        logSubsystem: "com.example.workbench",
        webUserAgent: "Workbench/1",
        keychainServicePrefix: "com.example.workbench")  // never change this after a release
}

/// The Keychain service your own `SecItem` code saves the Anthropic key under.
public func anthropicKeyService(host: BuildHost) -> String {
    host.agentIdentity.keychainService("anthropic")
}

/// AgentKit takes the same names as `identity:`. Leaving it out gives the chat another app's names.
@MainActor
public func makeChat(store: ProjectStore, projectID: UUID, builder: any AgentBuilding, host: BuildHost,
                     prompt: AgentPromptConfig,
                     backend: @escaping @MainActor (AgentModel) -> any AgentBackend) -> AgentChat {
    AgentChat(store: store, projectID: projectID, builder: builder, isKnownSymbol: { _ in true },
              backend: backend, identity: host.agentIdentity, prompt: prompt)
}
