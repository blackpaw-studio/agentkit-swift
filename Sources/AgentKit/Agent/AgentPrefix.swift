import Foundation

/// The part of every request that thinking-block signatures are bound to: the system prompt and the tool
/// definitions. A thread stores the pair it started with and replays it, so a relaunch or an app update can't
/// change the prefix under the signed thinking blocks already in the thread.
public struct AgentPrefix: Equatable, Sendable {
    public let system: String
    public let tools: [ToolSpec]
    /// What the tools may do. Not stored in a thread: `AgentChat` gives a reloaded thread's prefix the chat's policy.
    public let policy: ToolPolicy
    /// The app's instructions; the runner takes the first message's lead and the no-images line from it. Not stored in a
    /// thread: `AgentChat` gives a reloaded thread's prefix the chat's prompt.
    public let prompt: AgentPromptConfig

    /// `tools` should be `policy.tools(from:)` of what the build offers, so the two can't disagree.
    public init(system: String, tools: [ToolSpec], policy: ToolPolicy = .default, prompt: AgentPromptConfig = .init()) {
        self.system = system; self.tools = tools; self.policy = policy; self.prompt = prompt
    }

    /// The prompt's closure can't be compared, so its text fields stand for it.
    public static func == (lhs: AgentPrefix, rhs: AgentPrefix) -> Bool {
        lhs.system == rhs.system && lhs.tools == rhs.tools && lhs.policy == rhs.policy
            && lhs.prompt.seedLead == rhs.prompt.seedLead && lhs.prompt.buildUnavailableNote == rhs.prompt.buildUnavailableNote
            && lhs.prompt.noImagesLine == rhs.prompt.noImagesLine
    }

    /// What a thread stores and reads back: the system prompt and tools, with the default policy and prompt.
    var stored: AgentPrefix { AgentPrefix(system: system, tools: tools) }

    /// The same system prompt and tools, with `policy` and `prompt`: what a thread's stored prefix runs with.
    func with(policy: ToolPolicy, prompt: AgentPromptConfig) -> AgentPrefix {
        AgentPrefix(system: system, tools: tools, policy: policy, prompt: prompt)
    }

    /// This prefix with the store's root files mentioned by the file tools that take them; unchanged when there are none.
    func mentioning(rootFiles: [RootFile]) -> AgentPrefix {
        guard !rootFiles.isEmpty else { return self }
        return AgentPrefix(system: system, tools: tools.map { AgentTools.mentioning(rootFiles, in: $0) },
                           policy: policy, prompt: prompt)
    }

    /// What this build offers a new thread when no Brave key is set.
    public static var current: AgentPrefix { current(webSearch: false) }

    /// What this build offers a new thread. Without the iOS SDK, `build` and `run` are left out and the prompt says why.
    /// `web_search` and its prompt lines are in only when `webSearch` is true, which
    /// the caller decides from whether a Brave key exists at the moment the chat starts.
    /// The text comes from the app's `prompt`; the default is Appwright's. The default text and the tools name
    /// `identity`'s app. `policy` then removes the tools it doesn't offer; which tools go out strict is decided on that
    /// list when a request is encoded, so a policy can't raise the count.
    public static func current(webSearch: Bool, buildAvailable: Bool = true,
                               build: AgentPrompt.BuildContext = .unspecified,
                               prompt: AgentPromptConfig = AgentPromptConfig(), policy: ToolPolicy = .default,
                               identity: AgentIdentity = AgentIdentity()) -> AgentPrefix {
        AgentPrefix(system: prompt.system(webSearch, build.naming(identity.appName)) + (buildAvailable ? "" : prompt.buildUnavailableNote),
                    tools: policy.tools(from: AgentTools.specs(webSearch: webSearch, buildAvailable: buildAvailable, identity: identity)),
                    policy: policy, prompt: prompt)
    }
}
