import Testing
import Foundation
@testable import AgentKit

/// The default policy sends exactly what the agent sent before policies existed: the tool specs and the encoded `tools` of
/// a Claude and an OpenAI request, for every web-search × build combination, byte for byte against the recorded golden output.
@MainActor
@Suite struct ToolPolicyGoldenTests {
    private static let messages = [AgentMessage(role: .user, content: [.text("Build a tip calculator")])]
    private static let openAIModel = ModelMetadataTable.resolve(provider: .openai, id: "gpt-5.5")

    private static func prefix(webSearch: Bool, buildAvailable: Bool) -> AgentPrefix {
        AgentPrefix.current(webSearch: webSearch, buildAvailable: buildAvailable, policy: .default)
    }

    private static func tools(_ request: URLRequest) throws -> String {
        let body = try JSONValue.parse(try #require(request.httpBody))
        return try #require(body["tools"]).serialized()
    }

    @Test func defaultPolicyReproducesGolden() throws {
        var entries: [String] = []
        for provider in ["claude", "openai"] {
            for c in GoldenFile.combinations {
                let prefix = Self.prefix(webSearch: c.webSearch, buildAvailable: c.buildAvailable)
                #expect(prefix.policy == .default)
                let request = provider == "claude"
                    ? try ClaudeRequest.make(apiKey: "sk-ant-GOLDEN", model: .opus, system: "SYS", messages: Self.messages, tools: prefix.tools)
                    : try OpenAIChatRequest.make(endpoint: .openAI, apiKey: "sk-oa-GOLDEN", model: Self.openAIModel, system: "SYS",
                                                 messages: Self.messages, tools: prefix.tools)
                let key = "\(provider) \(GoldenFile.title(webSearch: c.webSearch, buildAvailable: c.buildAvailable))"
                entries.append("  \(JSONValue.string(key).serialized()): \(try Self.tools(request))")
            }
        }
        let actual = "{\n" + entries.joined(separator: ",\n") + "\n}\n"
        _ = try JSONValue.parse(actual)
        try GoldenFile.check(actual, against: "tool-request-golden.json")

        let sections = GoldenFile.combinations.map { c in
            let specs = Self.prefix(webSearch: c.webSearch, buildAvailable: c.buildAvailable).tools
            let strict = ClaudeRequest.strictToolIndices(specs)
            let lines = specs.enumerated().map { index, spec in
                [spec.name, String(strict.contains(index)), spec.description.replacingOccurrences(of: "\n", with: "\\n"),
                 spec.inputSchema.serialized()].joined(separator: "|")
            }
            return (title: GoldenFile.title(webSearch: c.webSearch, buildAvailable: c.buildAvailable), body: lines.joined(separator: "\n"))
        }
        try GoldenFile.check(GoldenFile.sections(sections), against: "tool-specs-golden.txt")
    }
}
