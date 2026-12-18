import Testing
import Foundation
@testable import AgentKit

private final class StubBuilder: AgentBuilding, @unchecked Sendable {
    private(set) var builds = 0
    func build(projectID: UUID) async -> AgentBuildResult { builds += 1; return .succeeded }
}

private func call(_ id: String, _ name: String, _ json: String) -> ContentBlock {
    .toolUse(id: id, name: name, input: try? JSONValue.parse(json), rawInput: json)
}
private func turn(_ stop: StopReason, _ content: [ContentBlock]) -> ScriptedBackend.Step {
    .turn(AgentTurn(content: content, stopReason: stop, usage: TokenUsage(), servedModel: "claude-opus-5-5"))
}

/// Each option: the default keeps the general behaviour, and the option on changes only what it names.
@MainActor @Suite struct ToolPolicyTests {
    private static let editTools: Set<String> = ["list_files", "read_file", "write_file", "edit_file", "delete_file", "build",
                                                 "write_asset", "set_build_setting", "add_package"]
    /// A policy that offers a few tools and refuses the rest.
    private static let narrow = ToolPolicy(offered: editTools, refusesUnoffered: true)

    private func make(_ steps: [ScriptedBackend.Step], prefix: AgentPrefix, builder: StubBuilder = StubBuilder(),
                      packages: (any AgentPackageManaging)? = nil)
        throws -> (AgentRunner, ScriptedBackend, ProjectStore, Project) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ToolPolicy-\(UUID().uuidString)")
        let store = ProjectStore(root: root)
        let project = try store.create(name: "Calc")
        let backend = ScriptedBackend(steps)
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: builder, isKnownSymbol: { _ in true }, packages: packages)
        return (AgentRunner(backend: backend, executor: executor, model: .opus, prefix: prefix), backend, store, project)
    }

    private func prefix(_ policy: ToolPolicy, lead: String = AgentPromptConfig().seedLead) -> AgentPrefix {
        AgentPrefix(system: "s", tools: policy.tools(from: AgentTools.specs(webSearch: true)), policy: policy,
                    prompt: AgentPromptConfig(seedLead: lead))
    }

    private static func firstResult(_ backend: ScriptedBackend) -> (text: String, isError: Bool)? {
        guard case .toolResult(_, let text, let isError, _, _)? = backend.requests[1].messages.last?.content.first else { return nil }
        return (text, isError)
    }

    // MARK: Offered tools

    @Test(arguments: [(false, true), (true, true), (false, false), (true, false)])
    func defaultPolicyOffersAppwrightsList(webSearch: Bool, buildAvailable: Bool) {
        let all = AgentTools.specs(webSearch: webSearch, buildAvailable: buildAvailable)
        #expect(ToolPolicy().tools(from: all) == all)
        #expect(ToolPolicy() == .default)
        #expect(AgentPrefix.current.policy == .default)
        #expect(AgentPrefix.current.tools == AgentTools.specs)
    }

    @Test func aPolicyOnlyRemovesTools() {
        let all = AgentTools.specs(webSearch: true)
        let kept = Self.narrow.tools(from: all)
        #expect(Set(kept.map(\.name)) == Self.editTools)
        #expect(kept.map(\.name) == all.map(\.name).filter(Self.editTools.contains), "the kit's order is kept")
        #expect(ToolPolicy(offered: ["build", "no_such_tool"]).tools(from: all).map(\.name) == ["build"])
    }

    @Test func theDefaultPolicyStillRunsAToolItDoesNotList() async throws {
        let steps = [turn(.toolUse, [call("r1", "rename_app", #"{"name":"Renamed"}"#)]), turn(.endTurn, [.text("ok")])]
        let (runner, _, store, project) = try make(steps, prefix: .current)
        await runner.run(prompt: "p")
        #expect(try store.load(project.id).name == "Renamed")
    }

    @Test(arguments: [("rename_app", #"{"name":"Hacked"}"#), ("ask_user", #"{"questions":[]}"#)])
    func anUnofferedToolIsRefusedBeforeItRuns(tool: String, input: String) async throws {
        let steps = [turn(.toolUse, [call("r1", tool, input)]), turn(.endTurn, [.text("ok")])]
        let (runner, backend, store, project) = try make(steps, prefix: prefix(Self.narrow))
        await runner.run(prompt: "p")
        #expect(try store.load(project.id).name == "Calc")
        let result = Self.firstResult(backend)
        #expect(result?.isError == true && result?.text.contains("Unknown tool \"\(tool)\"") == true)
    }

    @Test func offeringWithoutRefusingStillRunsOtherTools() async throws {
        let steps = [turn(.toolUse, [call("r1", "rename_app", #"{"name":"Renamed"}"#)]), turn(.endTurn, [.text("ok")])]
        let (runner, _, store, project) = try make(steps, prefix: prefix(ToolPolicy(offered: Self.editTools)))
        await runner.run(prompt: "p")
        #expect(try store.load(project.id).name == "Renamed")
    }

    @Test func theValidatorRefusesAKnownToolThatIsNotOffered() {
        let offered = Self.narrow.tools(from: AgentTools.specs).map(\.name)
        let refused = ToolValidator.validate(name: "rename_app", input: try? JSONValue.parse(#"{"name":"X"}"#), offering: offered)
        guard case .failure(let error) = refused else { Issue.record("rename_app passed"); return }
        #expect(error.message.hasPrefix("Unknown tool \"rename_app\"") && error.message.contains("write_file"))
        let accepted = ToolValidator.validate(name: "read_file", input: try? JSONValue.parse(#"{"name":"A.swift"}"#), offering: offered)
        #expect((try? accepted.get()) != nil)
    }

    // MARK: Read-only paths

    @Test func defaultPolicyWritesUnderTests() async throws {
        let steps = [turn(.toolUse, [call("t1", "write_file", #"{"name":"Tests/CalcTests.swift","contents":"x"}"#)]),
                     turn(.endTurn, [.text("ok")])]
        let (runner, _, store, project) = try make(steps, prefix: .current)
        await runner.run(prompt: "p")
        #expect(try store.read(path: "Tests/CalcTests.swift", in: project.id) == "x")
    }

    @Test(arguments: [
        ("write_file", #"{"name":"Tests/CalcTests.swift","contents":"import Testing"}"#),
        ("edit_file", #"{"name":"Tests/CalcTests.swift","edits":[{"old_text":"a","new_text":"b","replace_all":false}]}"#),
        ("delete_file", #"{"name":"Tests/CalcTests.swift"}"#),
    ])
    func aReadOnlyPrefixRefusesWritesUnderIt(tool: String, input: String) async throws {
        let steps = [turn(.toolUse, [call("t1", tool, input)]), turn(.endTurn, [.text("ok")])]
        let (runner, backend, store, project) = try make(steps, prefix: prefix(ToolPolicy(readOnlyPathPrefixes: ["Tests/"])))
        try store.write(path: "Tests/CalcTests.swift", contents: "a", in: project.id)
        await runner.run(prompt: "p")
        #expect(try store.read(path: "Tests/CalcTests.swift", in: project.id) == "a")
        #expect(Self.firstResult(backend)?.text == "Files under Tests/ can't be changed here. Change the app's own files instead.")
    }

    @Test func aReadOnlyPrefixStillLetsTheAppsOwnFilesChange() async throws {
        let steps = [turn(.toolUse, [call("t1", "write_file", #"{"name":"ContentView.swift","contents":"// new"}"#)]),
                     turn(.endTurn, [.text("ok")])]
        let (runner, _, store, project) = try make(steps, prefix: prefix(ToolPolicy(readOnlyPathPrefixes: ["Tests/"])))
        await runner.run(prompt: "p")
        #expect(try store.read(file: "ContentView.swift", in: project.id) == "// new")
    }

    // MARK: Address cap

    @Test(arguments: ["read_page", "download_asset", "add_package"])
    func addressCapRefusesLongURL(tool: String) throws {
        func refusal(_ length: Int, _ policy: ToolPolicy) throws -> ToolInputError? {
            let start = tool == "add_package" ? "https://github.com/a/" : "https://a.example/?"
            let url = start + String(repeating: "x", count: length - start.count)
            let json = tool == "download_asset" ? #"{"url":"\#(url)","name":"a.png"}"# : #"{"url":"\#(url)"}"#
            let call = try ToolValidator.validate(name: tool, input: try JSONValue.parse(json)).get()
            return policy.refusal(for: call, path: { try? ProjectPath($0) })
        }
        let capped = ToolPolicy(maxAddressBytes: 300)
        #expect(try refusal(300, capped) == nil)
        let error = try refusal(301, capped)
        #expect(error?.message == "That web address is too long. It can have at most 300 characters. "
            + "Use a shorter one, with nothing from the project or the request in it.")
        #expect(try refusal(5_000, .default) == nil, "the default has no cap")
    }

    // MARK: Rebuild rules

    private static func isSuccess(_ outcome: AgentRunner.Outcome?) -> Bool {
        if case .succeeded? = outcome { true } else { false }
    }

    private static let build = turn(.toolUse, [call("b", "build", "{}")])
    private static let setFlag = turn(.toolUse, [call("s", "set_build_setting", #"{"key":"custom_flags","value":"TIPS"}"#)])
    private static let png = #"{"name":"logo.png","contents":"iVBORw==","encoding":"base64"}"#
    private static let writeImage = turn(.toolUse, [call("w", "write_asset", png)])
    private static let done = turn(.endTurn, [.text("Done.")])
    /// Every rule flipped from the default.
    private static let strictStaleness = ToolPolicy(staleness: StalenessRules(sameBytesAssetIsChange: false, buildSettingMakesStale: true,
                                                                              addedPackageMakesStale: true))

    @Test func theDefaultStalenessRulesAreTheGeneralOnes() async throws {
        #expect(StalenessRules() == StalenessRules(sameBytesAssetIsChange: true, buildSettingMakesStale: false, addedPackageMakesStale: false))
        let builder = StubBuilder()
        let (runner, _, _, _) = try make([Self.build, Self.setFlag, Self.done], prefix: .current, builder: builder)
        await runner.run(prompt: "p")
        #expect(builder.builds == 1 && Self.isSuccess(runner.outcome))
        let second = StubBuilder()
        let (again, backend, _, _) = try make([Self.writeImage, Self.build, Self.writeImage, Self.done, Self.build, Self.done],
                                              prefix: .current, builder: second)
        await again.run(prompt: "p")
        #expect(second.builds == 2 && backend.requests.count == 6)
    }

    @Test func aSettingChangedAfterTheBuildAsksForAnotherBuild() async throws {
        let builder = StubBuilder()
        let (runner, backend, _, _) = try make([Self.build, Self.setFlag, Self.done, Self.build, Self.done],
                                               prefix: prefix(Self.strictStaleness), builder: builder)
        await runner.run(prompt: "p")
        #expect(builder.builds == 2 && backend.requests.count == 5, "the old binary isn't used")
        #expect(Self.isSuccess(runner.outcome))
    }

    @Test func aPackageAddedAfterTheBuildAsksForAnotherBuild() async throws {
        let builder = StubBuilder(), add = turn(.toolUse, [call("p", "add_package", #"{"url":"https://github.com/apple/swift-algorithms"}"#)])
        let (runner, backend, _, _) = try make([Self.build, add, Self.done, Self.build, Self.done], prefix: prefix(Self.strictStaleness),
                                               builder: builder, packages: FakePackages())
        await runner.run(prompt: "p")
        #expect(builder.builds == 2 && backend.requests.count == 5 && Self.isSuccess(runner.outcome))
    }

    @Test func aSettingAloneIsNotAnAnswer() async throws {
        let (runner, _, _, _) = try make([Self.setFlag, Self.done, Self.done], prefix: prefix(Self.strictStaleness))
        await runner.run(prompt: "p")
        #expect(runner.outcome == .endedWithoutBuild)
    }

    @Test func theSameSettingAgainChangesNothing() async throws {
        let builder = StubBuilder()
        let (runner, backend, _, _) = try make([Self.setFlag, Self.build, Self.setFlag, Self.done], prefix: prefix(Self.strictStaleness),
                                               builder: builder)
        await runner.run(prompt: "p")
        #expect(builder.builds == 1 && backend.requests.count == 4 && Self.isSuccess(runner.outcome))
    }

    @Test func theSameImageBytesAgainChangeNothing() async throws {
        let builder = StubBuilder()
        let (runner, backend, _, _) = try make([Self.writeImage, Self.build, Self.writeImage, Self.done], prefix: prefix(Self.strictStaleness),
                                               builder: builder)
        await runner.run(prompt: "p")
        #expect(builder.builds == 1 && backend.requests.count == 4 && Self.isSuccess(runner.outcome))
    }

    @Test func differentImageBytesDo() async throws {
        let builder = StubBuilder()
        let other = turn(.toolUse, [call("w", "write_asset", #"{"name":"logo.png","contents":"iVBORw0K","encoding":"base64"}"#)])
        let (runner, _, _, _) = try make([Self.writeImage, Self.build, other, Self.done, Self.build, Self.done],
                                         prefix: prefix(Self.strictStaleness), builder: builder)
        await runner.run(prompt: "p")
        #expect(builder.builds == 2)
    }

    // MARK: First message

    @Test func theDefaultSeedIsUnchanged() async throws {
        #expect(AgentPrefix.current.prompt.seedLead == "Build this iOS app:")
        let (runner, backend, _, _) = try make([turn(.endTurn, [.text("hi")])], prefix: .current)
        await runner.run(prompt: "a counter")
        guard case .text(let seed) = backend.requests[0].messages[0].content[0] else { Issue.record("not text"); return }
        #expect(seed.hasPrefix("Build this iOS app:\n\na counter\n\nThe project currently contains these files:\n"))
    }

    @Test func aSuppliedLeadIsUsed() async throws {
        let (runner, backend, _, _) = try make([turn(.endTurn, [.text("hi")])], prefix: prefix(.default, lead: "Tidy this app:"))
        await runner.run(prompt: "a counter")
        guard case .text(let seed) = backend.requests[0].messages[0].content[0] else { Issue.record("not text"); return }
        #expect(seed.hasPrefix("Tidy this app:\n\na counter\n\nThe project currently contains these files:\n"))
        #expect(!seed.contains("Build this iOS app"))
    }
}
