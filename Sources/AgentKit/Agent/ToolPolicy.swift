import Foundation

/// What a run's tools may do. The default offers every tool the build has and adds no limit of its own, which is the
/// general agent's behaviour. An app narrows it for its own runs.
public struct ToolPolicy: Equatable, Hashable, Sendable {
    /// The tools offered, by name; nil offers every tool the build has. It only filters: it can't add a tool, change their
    /// order or make one strict.
    public let offered: Set<String>?
    /// A call to a known tool that isn't offered is refused before it runs. Off, the model may still call any tool the app
    /// knows (a web search without a key gets its own message).
    public let refusesUnoffered: Bool
    /// Path prefixes (such as `Tests/`) whose files the file tools may read but never write, edit or delete.
    public let readOnlyPathPrefixes: [String]
    /// The longest web address, in UTF-8 bytes, that `read_page`, `download_asset` and `add_package` accept; nil for no
    /// limit beyond the tools' own. Whoever runs the server sees the address, so a cap makes leaking through one slow.
    public let maxAddressBytes: Int?
    /// Which tool effects leave the last build stale.
    public let staleness: StalenessRules

    public init(offered: Set<String>? = nil, refusesUnoffered: Bool = false, readOnlyPathPrefixes: [String] = [],
                maxAddressBytes: Int? = nil, staleness: StalenessRules = StalenessRules()) {
        self.offered = offered; self.refusesUnoffered = refusesUnoffered; self.readOnlyPathPrefixes = readOnlyPathPrefixes
        self.maxAddressBytes = maxAddressBytes; self.staleness = staleness
    }

    public static let `default` = ToolPolicy()

    /// The offered tools of `all`, in `all`'s order.
    public func tools(from all: [ToolSpec]) -> [ToolSpec] {
        guard let offered else { return all }
        return all.filter { offered.contains($0.name) }
    }

    /// Whether no read-only prefix covers `path`, a file's path in the project.
    func allowsChanges(to path: String) -> Bool { !readOnlyPathPrefixes.contains { path.hasPrefix($0) } }

    /// Why this policy refuses `tool`, or nil when it may run. `path` parses a file tool's path the way the project's store
    /// does (nil when the store would refuse it anyway).
    public func refusal(for tool: ToolCall, path: (String) -> ProjectPath?) -> ToolInputError? {
        switch tool {
        case .writeFile(let name, _), .editFile(let name, _), .deleteFile(let name):
            guard let path = path(name), let prefix = readOnlyPathPrefixes.first(where: { path.path.hasPrefix($0) }) else { return nil }
            return ToolInputError("Files under \(prefix) can't be changed here. Change the app's own files instead.")
        case .readPage(let url, _), .downloadAsset(let url, _), .addPackage(let url, _):
            guard let maxAddressBytes, url.utf8.count > maxAddressBytes else { return nil }
            return ToolInputError("That web address is too long. It can have at most \(maxAddressBytes) characters. "
                + "Use a shorter one, with nothing from the project or the request in it.")
        default:
            return nil
        }
    }
}

/// Which tool effects leave the last build stale, so a run must build again before it can end with an answer.
/// The defaults are the general agent's.
public struct StalenessRules: Equatable, Hashable, Sendable {
    /// An asset write with the bytes the asset already had still counts as a change.
    public let sameBytesAssetIsChange: Bool
    /// A build setting that really changed makes the last build stale and counts as a change to the project.
    public let buildSettingMakesStale: Bool
    /// An added package makes the last build stale.
    public let addedPackageMakesStale: Bool

    public init(sameBytesAssetIsChange: Bool = true, buildSettingMakesStale: Bool = false, addedPackageMakesStale: Bool = false) {
        self.sameBytesAssetIsChange = sameBytesAssetIsChange; self.buildSettingMakesStale = buildSettingMakesStale
        self.addedPackageMakesStale = addedPackageMakesStale
    }
}

/// Checks a policy against the provider's limits on strict tools for every tool list the build can offer. A request over
/// them is refused outright, so each app runs its own policy through this in its tests.
public enum StrictToolCheck {
    /// The provider's limit on strict tools in one request.
    public static let maxStrictTools = ClaudeRequest.maxStrictTools

    /// What is wrong with `policy`, in words; empty when it fits.
    public static func problems(for policy: ToolPolicy) -> [String] {
        let known = Set(AgentTools.toolNames)
        let unknown = (policy.offered ?? []).subtracting(known).sorted().map { "\($0) is not a tool" }
        let combinations = [(false, true), (true, true), (false, false), (true, false)]
        return unknown + combinations.flatMap { webSearch, buildAvailable in
            problems(for: policy, all: AgentTools.specs(webSearch: webSearch, buildAvailable: buildAvailable),
                     label: "webSearch \(webSearch), buildAvailable \(buildAvailable)")
        }
    }

    private static func problems(for policy: ToolPolicy, all: [ToolSpec], label: String) -> [String] {
        let tools = policy.tools(from: all)
        let strict = ClaudeRequest.strictToolIndices(tools).map { tools[$0].name }
        let unfiltered = Set(ClaudeRequest.strictToolIndices(all).map { all[$0].name })
        let candidates = tools.filter { AgentTools.strictToolNames.contains($0.name) }.count
        let budget = ClaudeRequest.strictBudget(of: tools, at: ClaudeRequest.strictToolIndices(tools))
        return [
            candidates > maxStrictTools ? "\(label): \(candidates) strict tools, more than \(maxStrictTools)" : nil,
            budget.fits ? nil : "\(label): the strict schemas exceed the optional or union parameter budget",
            Set(strict).isSubset(of: unfiltered) ? nil : "\(label): the policy makes a tool strict that isn't otherwise",
        ].compactMap { $0 }
    }
}
