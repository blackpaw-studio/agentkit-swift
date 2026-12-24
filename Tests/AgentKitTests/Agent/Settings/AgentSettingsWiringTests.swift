import Testing
import Foundation
@testable import AgentKit

/// Another app's identity and prompt reach every consumer that used to hard-code Appwright's.
private let other = AgentIdentity(appName: "Other", linkScheme: "other", linkHost: "chat",
                                  backgroundTaskFallbackPrefix: "com.example.other.agent.", logSubsystem: "com.example.other",
                                  webUserAgent: "Other/2", keychainServicePrefix: "com.example.other")
private let otherPrompt = AgentPromptConfig(system: { webSearch, build in "OTHER web=\(webSearch) minOS=\(build.minOS ?? "-")" },
                                            buildUnavailableNote: " [no sdk]", noImagesLine: " [no images]", seedLead: "Change this app:")
private let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

private struct StubBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

/// Answers `https://ua.test/...` with the request's User-Agent as the body.
final class UserAgentEchoProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "ua.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((request.value(forHTTPHeaderField: "User-Agent") ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
private func project() throws -> (ProjectStore, Project) {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Wiring-\(UUID().uuidString)"))
    return (store, try store.create(name: "T"))
}

private let textOnly = ModelMetadataTable.resolve(provider: .custom, id: "text-only")
private let hello = ScriptedBackend.Step.turn(AgentTurn(content: [.text("hi")], stopReason: .endTurn, usage: TokenUsage(), servedModel: "text-only"))

@MainActor @Suite struct AgentSettingsWiringTests {
    // MARK: Identity

    @Test func agentLinksUseTheIdentitysSchemeAndHost() throws {
        let url = AgentDeepLink.url(projectID: projectID, identity: other)
        #expect(url.absoluteString == "other://chat/\(projectID.uuidString)")
        #expect(AgentDeepLink.projectID(from: url, identity: other) == projectID)
        #expect(AgentDeepLink.projectID(from: AgentDeepLink.url(projectID: projectID), identity: other) == nil)
    }

    @Test func theRouterHandlesOnlyItsIdentitysLinks() {
        let router = AgentDeepLinkRouter(identity: other)
        #expect(!router.handle(AgentDeepLink.url(projectID: projectID)))
        #expect(router.handle(AgentDeepLink.url(projectID: projectID, identity: other)))
        #expect(router.request?.projectID == projectID)
    }

    @Test func notificationsLinkWithTheIdentitysScheme() throws {
        let policy = AgentNotificationPolicy(projectID: projectID, projectName: "T", identity: other)
        let note = try #require(policy.decide(.readyToTest, appIsForeground: false))
        #expect(note.deepLink == AgentDeepLink.url(projectID: projectID, identity: other))
    }

    @Test func backgroundTasksFallBackToTheIdentitysPrefixButFollowTheBundle() {
        #expect(BackgroundIdentifiers.prefix(bundleID: nil, identity: other) == "com.example.other.agent.")
        #expect(BackgroundIdentifiers.prefix(bundleID: "com.example.other.ABCDE", identity: other) == "com.example.other.ABCDE.agent.")
    }

    @Test func theBackgroundNoteNamesTheIdentitysApp() {
        #expect(AgentBackgroundNote.text(for: .registrationRefused, identity: other)
            == "Background runs aren't available with this install. Keep Other open while the agent works.")
        #expect(AgentBackgroundNote.text(for: .available, identity: other) == nil)
    }

    @Test func assetDownloadsSendTheIdentitysUserAgent() async throws {
        let fetcher = URLSessionAssetFetcher(identity: other, configure: { $0.protocolClasses = [UserAgentEchoProtocol.self] })
        let hop = try await fetcher.get(URL(string: "https://ua.test/a.png")!, maxBytes: 1024)
        guard case .body(_, _, _, let chunks, _) = hop else { Issue.record("expected a body"); return }
        var body = Data()
        for try await chunk in chunks { body.append(chunk) }
        #expect(String(decoding: body, as: UTF8.self) == "Other/2")
    }

    @Test func appleDocsRequestsSendTheIdentitysUserAgent() async throws {
        func sent(_ identity: AgentIdentity) async throws -> String {
            let fetcher = URLSessionDocsFetcher(identity: identity, configure: { $0.protocolClasses = [UserAgentEchoProtocol.self] })
            return String(decoding: try await fetcher.fetch(URL(string: "https://ua.test/x.json")!).data, as: UTF8.self)
        }
        #expect(try await sent(other) == "Other/2")
        #expect(try await sent(AgentIdentity()) == AppwrightIdentityPins.webUserAgent)
    }

    /// The goldens hold the same text with Appwright's name.
    @Test func thePromptAndToolsNameTheIdentitysApp() throws {
        let prefix = AgentPrefix.current(webSearch: true, identity: other)
        #expect(prefix.system.contains("Inside Other, tapping a notification reopens the app."))
        #expect(prefix.tools.contains { $0.name == "add_package" && $0.description.contains("to the app: Other downloads it,") })
        #expect(!prefix.system.contains("Appwright"))
        #expect(prefix.tools.filter { $0.description.contains("Appwright") }.map(\.name) == [])
    }

    @Test func aPromptThatAddsToTheDefaultOneNamesTheIdentitysAppToo() {
        let wrapped = AgentPromptConfig(system: { AgentPrompt.system(webSearch: $0, build: $1) + "\nMore." })
        #expect(AgentPrefix.current(webSearch: false, prompt: wrapped, identity: other).system.contains("Inside Other,"))
    }

    @Test func aChatsRequestsNameTheIdentitysApp() async throws {
        let (store, project) = try project()
        let backend = ScriptedBackend([hello])
        let chat = AgentChat(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend }, identity: other)
        _ = try await chat.send("hello", model: "claude-opus-5-5")
        let request = try #require(backend.requests.first)
        #expect(request.system.contains("Inside Other,"))
        #expect(!(request.system + request.tools.map(\.description).joined()).contains("Appwright"))
    }

    @Test func anEvalsRequestsNameTheIdentitysApp() async throws {
        let (store, _) = try project()
        let backend = ScriptedBackend([hello])
        await EvalRunner(prompts: ["a counter"], store: store, model: .opus, makeBackend: { _ in backend }, builder: StubBuilder(),
                         isKnownSymbol: { _ in true }, identity: other, onRunFinished: { _, _, _ in nil }).run()
        let request = try #require(backend.requests.first)
        #expect(request.system.contains("Inside Other,"))
        #expect(!(request.system + request.tools.map(\.description).joined()).contains("Appwright"))
    }

    @Test func aPackageListFromANewerVersionNamesTheIdentitysApp() async throws {
        let (store, project) = try project()
        let directory = store.directory(project.id)
        try Data(#"{"version":9}"#.utf8).write(to: directory.appendingPathComponent(PackagesResolved.fileName))
        struct NoSource: PackageSource {
            func tags(of identity: PackageIdentity) async throws -> [PackageTag] { [] }
            func archive(of identity: PackageIdentity, tag: PackageTag, to file: URL) async throws {}
        }
        func problem(_ identity: AgentIdentity) async -> String? {
            let setup = PackageSetup(source: NoSource(), store: PackageSourceStore(root: directory.appendingPathComponent("cache")), identity: identity)
            do { _ = try await setup.manager(projectDirectory: directory).list(); return nil } catch { return error.message(for: .model) }
        }
        #expect(await problem(other) == "Packages.resolved is from a newer Other (format 9).")
        #expect(await problem(AgentIdentity()) == "Packages.resolved is from a newer Appwright (format 9).")
    }

    @Test func theRunnerKeepsTheIdentityItsContextGuardLogsUnder() throws {
        let (store, project) = try project()
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true })
        #expect(AgentRunner(backend: ScriptedBackend([]), executor: executor, model: .opus, identity: other).identity == other)
        #expect(AgentRunner(backend: ScriptedBackend([]), executor: executor, model: .opus).identity == AgentIdentity())
    }

    // MARK: Prompt

    @Test func thePrefixUsesThePromptsSystemAndBuildNote() {
        let build = AgentPrompt.BuildContext(minOS: "18.0")
        #expect(AgentPrefix.current(webSearch: true, build: build, prompt: otherPrompt).system == "OTHER web=true minOS=18.0")
        #expect(AgentPrefix.current(webSearch: false, buildAvailable: false, prompt: otherPrompt).system == "OTHER web=false minOS=- [no sdk]")
    }

    @Test func aSeededRunOpensWithThePromptsLead() async throws {
        let (store, project) = try project()
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true })
        let backend = ScriptedBackend([hello])
        await AgentRunner(backend: backend, executor: executor, model: .opus,
                          prefix: AgentPrefix.current(webSearch: false, prompt: otherPrompt)).run(prompt: "a counter")
        let first = try #require(backend.requests.first?.messages.first?.content.first)
        guard case .text(let text) = first else { Issue.record("expected text"); return }
        #expect(text.hasPrefix("Change this app:\n\na counter\n\n"))
    }

    @Test func aChatUsesItsPromptForNewThreadsAndModelsWithoutImages() async throws {
        let (store, project) = try project()
        let backend = ScriptedBackend([hello])
        let chat = AgentChat(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend }, resolveModel: { _, _ in textOnly }, prompt: otherPrompt)
        _ = try await chat.send("hello", model: textOnly.id)
        #expect(backend.requests.first?.system == "OTHER web=false minOS=- [no images]")
    }

    // MARK: Tool policy

    /// A thread stores only its system prompt and tools, so a reopened chat must put its own policy and prompt back on them.
    @Test func aReopenedThreadRunsWithTheChatsPolicyAndPrompt() async throws {
        let (store, project) = try project()
        let policy = ToolPolicy(offered: ["list_files", "read_file", "write_file"], refusesUnoffered: true)
        func chat(_ backend: ScriptedBackend) -> AgentChat {
            AgentChat(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true },
                      backend: { _ in backend }, resolveModel: { _, _ in textOnly }, prompt: otherPrompt, policy: policy)
        }
        let first = ScriptedBackend([hello])
        _ = try await chat(first).send("hello", model: textOnly.id)
        #expect(first.requests.first?.tools.map(\.name) == ["list_files", "read_file", "write_file"])

        let input = #"{"name":"Renamed"}"#
        let rename = ScriptedBackend.Step.turn(AgentTurn(content: [.toolUse(id: "r", name: "rename_app", input: try? JSONValue.parse(input),
                                                                            rawInput: input)],
                                                         stopReason: .toolUse, usage: TokenUsage(), servedModel: "text-only"))
        let second = ScriptedBackend([rename, hello])
        _ = try await chat(second).send("rename it", model: textOnly.id)
        #expect(try store.load(project.id).name == "T", "the unoffered call is refused after the reopen too")
        #expect(second.requests.first?.system == first.requests.first?.system)
        #expect(second.requests.first?.system == "OTHER web=false minOS=- [no images]")
    }

    /// A custom `prefix:` closure should be built with the chat's policy, but one that isn't (here every tool, with the
    /// default policy) still can't let a run call a tool the chat's policy doesn't offer.
    @Test func aPrefixClosureThatIgnoresThePolicyCantWidenIt() async throws {
        let (store, project) = try project()
        let policy = ToolPolicy(offered: ["list_files", "read_file", "write_file"], refusesUnoffered: true)
        let input = #"{"name":"Renamed"}"#
        let rename = ScriptedBackend.Step.turn(AgentTurn(content: [.toolUse(id: "r", name: "rename_app", input: try? JSONValue.parse(input),
                                                                            rawInput: input)],
                                                         stopReason: .toolUse, usage: TokenUsage(), servedModel: "text-only"))
        let backend = ScriptedBackend([rename, hello])
        let chat = AgentChat(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend }, resolveModel: { _, _ in textOnly },
                             prefix: { AgentPrefix.current(webSearch: false) }, policy: policy)
        _ = try await chat.send("rename it", model: textOnly.id)
        #expect(backend.requests.first?.tools.contains { $0.name == "rename_app" } == true, "the closure offered it")
        #expect(try store.load(project.id).name == "T", "the chat's policy refused it")
    }

    /// The same for a runner given tools its policy doesn't offer, as a thread resumed under a narrower policy has.
    @Test func aRunnerRefusesItsPrefixsToolsThatThePolicyDoesntOffer() async throws {
        let (store, project) = try project()
        let wide = AgentPrefix.current(webSearch: false)
        let narrow = AgentPrefix(system: wide.system, tools: wide.tools,
                                 policy: ToolPolicy(offered: ["list_files", "read_file", "write_file"], refusesUnoffered: true))
        let input = #"{"name":"Renamed"}"#
        let rename = ScriptedBackend.Step.turn(AgentTurn(content: [.toolUse(id: "r", name: "rename_app", input: try? JSONValue.parse(input),
                                                                            rawInput: input)],
                                                         stopReason: .toolUse, usage: TokenUsage(), servedModel: "opus"))
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true })
        let backend = ScriptedBackend([rename, hello])
        await AgentRunner(backend: backend, executor: executor, model: .opus, prefix: narrow).run(prompt: "rename it")
        #expect(try store.load(project.id).name == "T")
        guard case .toolResult(_, let text, let isError, _, _)? = backend.requests.last?.messages.last?.content.first else {
            Issue.record("no result"); return
        }
        #expect(isError && text.hasPrefix("Unknown tool \"rename_app\""))
    }
}
