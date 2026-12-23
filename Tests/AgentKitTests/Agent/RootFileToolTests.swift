import Testing
import Foundation
@testable import AgentKit

private struct FakeBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

private let plist = RootFile(name: "Info.plist", maxBytes: 64, isAgentEditable: true)
private let entitlements = RootFile(name: "App.entitlements", maxBytes: 64, isAgentEditable: true)
private let icon = RootFile(name: "AppIcon.png", maxBytes: 64, isAgentEditable: false)
private let fileTools = ["read_file", "write_file", "edit_file", "delete_file"]

private struct Fixture {
    let store: ProjectStore
    let project: Project
    let executor: ProjectToolExecutor

    init(_ rootFiles: [RootFile] = [plist, entitlements, icon]) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RootToolTests-\(UUID().uuidString)")
        store = ProjectStore(root: root, rootFiles: rootFiles)
        project = try store.create(name: "T")
        executor = ProjectToolExecutor(store: store, projectID: project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true })
    }

    func url(_ name: String) -> URL { store.directory(project.id).appendingPathComponent(name) }
    func put(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: url(name)) }
    func text(_ name: String) -> String? { try? String(contentsOf: url(name), encoding: .utf8) }

    /// The call as the runner takes it: validated against the store's root files, then run.
    func call(_ tool: String, _ input: [String: JSONValue]) async -> ToolOutcome {
        let object = JSONValue.object(input.map { .init(key: $0.key, value: $0.value) })
        switch ToolValidator.validate(name: tool, input: object, rootFiles: store.rootFiles) {
        case .failure(let error): return ToolOutcome(text: error.message, isError: true)
        case .success(let call): return await executor.run(call)
        }
    }

    func call(_ tool: String, _ input: [String: String]) async -> ToolOutcome {
        await call(tool, input.mapValues(JSONValue.string))
    }

    func input(_ tool: String, name: String) -> [String: JSONValue] {
        var input: [String: JSONValue] = ["name": .string(name)]
        if tool == "write_file" { input["contents"] = .string("new") }
        if tool == "edit_file" {
            input["edits"] = .array([.object(["old_text": .string("old"), "new_text": .string("new"), "replace_all": .bool(false)])])
        }
        return input
    }
}

@Suite struct RootFileToolTests {
    @Test func anEnabledTextRootFileIsWrittenReadEditedSearchedAndDeleted() async throws {
        let fx = try Fixture()
        let written = await fx.call("write_file", ["name": "Info.plist", "contents": "<key>a</key>"])
        #expect(written.effect == .wroteFile(name: "Info.plist", bytes: 12, change: LineDiff.compute(old: nil, new: "<key>a</key>")))
        #expect(await fx.call("read_file", ["name": "Info.plist"]).text == "<key>a</key>")
        let edited = await fx.call("edit_file", ["name": .string("Info.plist"), "edits": .array([
            .object(["old_text": .string(">a<"), "new_text": .string(">b<"), "replace_all": .bool(false)])])])
        #expect(!edited.isError)
        #expect(fx.text("Info.plist") == "<key>b</key>")
        #expect(await fx.call("grep_files", ["pattern": "key"]).text == "Info.plist:1: <key>b</key>")
        #expect(await fx.call("grep_files", ["pattern": "key", "file": "Info.plist"]).text == "Info.plist:1: <key>b</key>")
        let deleted = await fx.call("delete_file", ["name": "Info.plist"])
        #expect(deleted.effect == .deletedFile(name: "Info.plist"))
        #expect(fx.text("Info.plist") == nil)
        #expect(try fx.store.load(fx.project.id).fileOrder == fx.project.fileOrder)
    }

    @Test(arguments: fileTools)
    func rootFilesAreRefusedUnlessTheStoreEnablesThem(tool: String) async throws {
        let fx = try Fixture([])
        try fx.put("Info.plist", "old")
        #expect(await fx.call(tool, fx.input(tool, name: "Info.plist")).isError)
        #expect(fx.text("Info.plist") == "old")
    }

    @Test(arguments: fileTools, ["info.plist", "INFO.PLIST", "../Info.plist", "./Info.plist", "Tests/Info.plist",
                                 "Assets/../Info.plist", "Info.plist/", "Info.plist\n"])
    func anyOtherSpellingIsRefused(tool: String, name: String) async throws {
        let fx = try Fixture()
        try fx.put("Info.plist", "old")
        #expect(await fx.call(tool, fx.input(tool, name: name)).isError)
        #expect(fx.text("Info.plist") == "old")
    }

    @Test(arguments: ["write_file", "edit_file"])
    func aChangeOverTheSizeCapWritesNothing(tool: String) async throws {
        let fx = try Fixture()
        try fx.put("Info.plist", "old")
        let long = String(repeating: "x", count: 65)
        let input: [String: JSONValue] = tool == "write_file" ? ["name": .string("Info.plist"), "contents": .string(long)]
            : ["name": .string("Info.plist"), "edits": .array([.object(["old_text": .string("old"), "new_text": .string(long), "replace_all": .bool(false)])])]
        let out = await fx.call(tool, input)
        #expect(out.isError && out.text.contains("65") && out.text.contains("64"))
        #expect(fx.text("Info.plist") == "old")
    }

    @Test func anOversizedFileOnDiskIsNotReadOrSearchedButCanBeReplaced() async throws {
        let fx = try Fixture()
        try fx.put("Info.plist", String(repeating: "x", count: 65))
        #expect(await fx.call("read_file", ["name": "Info.plist"]).isError)
        #expect(await fx.call("grep_files", ["pattern": "x", "file": "Info.plist"]).isError)
        #expect(!(await fx.call("write_file", ["name": "Info.plist", "contents": "small"]).isError))
        #expect(fx.text("Info.plist") == "small")
    }

    @Test(arguments: fileTools)
    func aSymbolicLinkIsNeverFollowed(tool: String) async throws {
        let fx = try Fixture()
        let outside = fx.store.root.appendingPathComponent("outside")
        try Data("old".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: fx.url("Info.plist"), withDestinationURL: outside)
        let out = await fx.call(tool, fx.input(tool, name: "Info.plist"))
        #expect(out.isError && out.text.contains("link"))
        #expect(try String(contentsOf: outside, encoding: .utf8) == "old")
        #expect((await fx.call("grep_files", ["pattern": "old"])).text == "No matches.")
    }

    @Test(arguments: fileTools)
    func aFileTheAgentMayNotEditIsRefusedWithTheReason(tool: String) async throws {
        let fx = try Fixture()
        try fx.put("AppIcon.png", "old")
        let out = await fx.call(tool, fx.input(tool, name: "AppIcon.png"))
        #expect(out.isError && out.text.contains("managed by the app"))
        #expect(fx.text("AppIcon.png") == "old")
    }

    @Test func aFileTheAgentMayNotEditIsNotSearched() async throws {
        let fx = try Fixture()
        try fx.put("AppIcon.png", "needle")
        #expect(await fx.call("grep_files", ["pattern": "needle"]).text == "No matches.")
        let named = await fx.call("grep_files", ["pattern": "needle", "file": "AppIcon.png"])
        #expect(named.isError && named.text.contains("managed by the app"))
    }

    @Test func listFilesShowsTheRootFilesThatExistAndMarksTheOnesManagedByTheApp() async throws {
        let fx = try Fixture()
        try fx.put("Info.plist", "x")
        try fx.put("AppIcon.png", "x")
        let listed = await fx.call("list_files", [String: String]()).text
        let size = AssetSize.label(1)
        #expect(listed.contains("Root files:\n- Info.plist (\(size))\n- AppIcon.png (\(size), managed by the app: not readable or editable)\n\n"))
        #expect(!listed.contains("App.entitlements"))
    }

    @Test func anAssetStaysReachableWhileNoRootFileHasItsName() async throws {
        let fx = try Fixture()
        _ = await fx.call("write_asset", ["name": "AppIcon.png", "contents": "x"])
        #expect(try fx.executor.assetStore().list().map(\.name) == ["AppIcon.png"])
        #expect(await fx.call("delete_file", ["name": "AppIcon.png"]).effect == .deletedAsset(name: "AppIcon.png"))
    }

    @Test @MainActor func aReadOnlyPrefixAlsoCoversARootFile() throws {
        let fx = try Fixture()
        let policy = ToolPolicy(readOnlyPathPrefixes: ["Info."])
        let runner = AgentRunner(backend: ScriptedBackend([]), executor: fx.executor, model: .opus,
                                 prefix: AgentPrefix(system: "", tools: [], policy: policy))
        guard case .failure = runner.screened(.success(.deleteFile(name: "Info.plist"))) else {
            Issue.record("the policy let a protected root file through")
            return
        }
    }
}

@Suite struct RootFileToolDescriptionTests {
    private let plain = AgentPrefix.current(webSearch: true)
    private func description(_ tool: String, in prefix: AgentPrefix) throws -> String {
        let spec = try #require(prefix.tools.first { $0.name == tool })
        return spec.description + spec.inputSchema.serialized()
    }

    @Test func withoutRootFilesTheToolsAreUnchanged() {
        #expect(plain.mentioning(rootFiles: []) == plain)
    }

    @Test func enabledRootFilesAreNamedByTheFileToolsAndNoToolIsAdded() throws {
        let prefix = plain.mentioning(rootFiles: [plist, icon])
        #expect(prefix.tools.map(\.name) == plain.tools.map(\.name))
        for tool in fileTools + ["grep_files", "list_files"] {
            #expect(try description(tool, in: prefix).contains("Info.plist"), "\(tool)")
        }
        #expect(try description("list_files", in: prefix).contains("AppIcon.png"))
        #expect(try !description("write_file", in: prefix).contains("AppIcon.png"))
        for tool in prefix.tools where !(fileTools + ["grep_files", "list_files"]).contains(tool.name) {
            #expect(tool == plain.tools.first { $0.name == tool.name })
        }
        #expect(prefix.mentioning(rootFiles: [plist, icon]) == prefix)
    }

    @Test @MainActor func aNewChatTellsTheModelAboutRootFilesAndLetsItWriteThem() async throws {
        let fx = try Fixture()
        let input = #"{"name":"Info.plist","contents":"<plist/>"}"#
        let backend = ScriptedBackend([
            .turn(AgentTurn(content: [.toolUse(id: "w", name: "write_file", input: try JSONValue.parse(input), rawInput: input)],
                            stopReason: .toolUse, usage: TokenUsage(), servedModel: "claude-opus-5-5")),
            .turn(AgentTurn(content: [.toolUse(id: "b", name: "build", input: .object([]), rawInput: "{}")],
                            stopReason: .toolUse, usage: TokenUsage(), servedModel: "claude-opus-5-5")),
            .turn(AgentTurn(content: [.text("Done.")], stopReason: .endTurn, usage: TokenUsage(), servedModel: "claude-opus-5-5")),
        ])
        let chat = AgentChat(store: fx.store, projectID: fx.project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend })
        _ = try await chat.send("Add a usage string.", model: "claude-opus-5-5")
        let tools = try #require(backend.requests.first?.tools)
        #expect(tools.first { $0.name == "write_file" }?.description.contains("Info.plist") == true)
        #expect(fx.text("Info.plist") == "<plist/>")
    }
}
