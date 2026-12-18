import Testing
import Foundation
@testable import AgentKit

/// Appwright's identity strings as of the AgentKit split. `AgentIdentity()`'s defaults must reproduce them exactly:
/// a changed Keychain service loses saved keys, and a changed link scheme breaks notification and widget links.
enum AppwrightIdentityPins {
    static let appName = "Appwright"
    static let linkScheme = "appwright"
    static let linkHost = "agent"
    static let backgroundTaskFallbackPrefix = "studio.blackpaw.appwright.agent."
    static let backgroundNote = "Background runs aren't available with this install. Keep Appwright open while the agent works."
    static let logSubsystem = "studio.blackpaw.appwright"
    static let webUserAgent = "Appwright/1 (+https://github.com/blackpaw-studio/appwright)"
    static let keychainServicePrefix = "studio.blackpaw.appwright"
    /// The app's `KeychainKeyStore` services, by the name `AgentIdentity.keychainService(_:)` takes.
    static let keychainServices: [String: String] = [
        "anthropic": "studio.blackpaw.appwright.anthropic",
        "brave-search": "studio.blackpaw.appwright.brave-search",
        "openai": "studio.blackpaw.appwright.openai",
        "deepseek": "studio.blackpaw.appwright.deepseek",
        "openrouter": "studio.blackpaw.appwright.openrouter",
        "github": "studio.blackpaw.appwright.github",
        "custom": "studio.blackpaw.appwright.custom",
    ]
}

@Suite struct AgentIdentityPinTests {
    @Test func agentLinksUseTheAppwrightSchemeAndAgentHost() throws {
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        #expect(AgentDeepLink.url(projectID: id).absoluteString == "appwright://agent/00000000-0000-0000-0000-000000000001")
    }

    @Test func backgroundTasksFallBackToTheAppwrightPrefix() {
        #expect(BackgroundIdentifiers.prefix(bundleID: nil) == AppwrightIdentityPins.backgroundTaskFallbackPrefix)
    }

    @Test func theBackgroundNoteNamesAppwright() {
        #expect(AgentBackgroundNote.text(for: .registrationRefused) == AppwrightIdentityPins.backgroundNote)
    }

    @Test func assetDownloadsIdentifyAsAppwright() {
        let request = URLSessionAssetFetcher.makeRequest(URL(string: "https://example.com/a.png")!)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == AppwrightIdentityPins.webUserAgent)
    }

    @MainActor @Test func theContextGuardLogsUnderTheAppwrightSubsystem() throws {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Pin-\(UUID().uuidString)"))
        let project = try store.create(name: "T")
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: PinBuilder(), isKnownSymbol: { _ in true })
        let runner = AgentRunner(backend: ScriptedBackend([]), executor: executor, model: .opus)
        #expect(runner.identity.logSubsystem == AppwrightIdentityPins.logSubsystem)
        #expect(AgentRunner.guardLogCategory == "context-guard")
    }
}

private struct PinBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}
