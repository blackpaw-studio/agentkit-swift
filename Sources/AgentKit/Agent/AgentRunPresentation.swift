import Foundation

/// The run screen's header figures: turn and failed-build counts against their caps, tokens and cost.
public struct AgentRunHeader: Equatable, Sendable {
    public let turns: String
    public let failedBuilds: String
    public let tokensIn: String
    public let tokensOut: String
    /// Cache reads plus cache writes.
    public let tokensCached: String
    public let cost: String

    public init(turns: Int, failedBuilds: Int, caps: AgentRunner.Caps, usage: TokenUsage, costUSD: Double?) {
        self.turns = "\(turns)/\(caps.maxTurns)"
        self.failedBuilds = "\(failedBuilds)/\(caps.maxFailedBuilds)"
        tokensIn = AgentFormat.tokens(usage.input)
        tokensOut = AgentFormat.tokens(usage.output)
        tokensCached = AgentFormat.tokens(usage.cacheRead + usage.cacheWrite)
        cost = Pricing.format(costUSD)
    }

    /// What the agent is doing right now, or nil once the run is over.
    public static func status(_ phase: AgentRunner.Phase) -> String? {
        switch phase {
        case .idle: String(localized: "Starting", bundle: .module)
        case .thinking: String(localized: "Thinking", bundle: .module)
        case .tool(let name):
            switch name {
            case "write_file": String(localized: "Writing files", bundle: .module)
            case AgentTools.editFileName: String(localized: "Editing files", bundle: .module)
            case "read_file", "list_files": String(localized: "Reading files", bundle: .module)
            case "delete_file": String(localized: "Deleting a file", bundle: .module)
            case AgentTools.grepFilesName: String(localized: "Searching files", bundle: .module)
            default: AgentLogPresentation.label(of: name)
            }
        case .building: String(localized: "Building", bundle: .module)
        case .runningApp: String(localized: "Running the app", bundle: .module)
        case .paused: String(localized: "Waiting for you to come back", bundle: .module)
        case .asking: String(localized: "Waiting for your answers", bundle: .module)
        case .finished: nil
        }
    }
}

/// How a finished run is presented: what happened, what to show, and what the user can do next.
public struct AgentOutcomeSummary: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// The saved key needs checking or replacing.
        case openSettings
        /// There is no key yet: the "Add an API key" sheet.
        case addKey
    }

    public let tone: AgentLogRow.Tone
    public let symbol: String
    public let title: String
    public let message: String
    /// Text shown as-is (an API error body, a refusal category, a build problem).
    public let detail: String?
    /// Errors first, then warnings.
    public let diagnostics: [Diagnostic]
    public let action: Action?
    /// The final build should be launched in the embedded runtime.
    public let launches: Bool
    /// The chat can't go on, so the card offers New Chat.
    public let offersNewChat: Bool

    public init(_ outcome: AgentRunner.Outcome, caps: AgentRunner.Caps) {
        var tone = AgentLogRow.Tone.warning
        var detail: String?
        var diagnostics: [Diagnostic] = []
        var action: Action?
        var launches = false
        var offersNewChat = false
        let symbol: String, title: String, message: String
        switch outcome {
        case .succeeded(let launched):
            (tone, symbol, title, launches) = (.success, "checkmark.seal.fill", String(localized: "App Built", bundle: .module), launched)
            message = String(localized: "It compiled on this iPhone. Launching it now.", bundle: .module)
        case .failedBuilds(let found):
            (tone, symbol, title) = (.failure, "xmark.octagon.fill", String(localized: "Still Not Compiling", bundle: .module))
            message = String(localized: "The project failed to build \(String(caps.maxFailedBuilds)) times, so the agent stopped. These are the last errors.", bundle: .module)
            diagnostics = found.filter { $0.severity == .error } + found.filter { $0.severity != .error }
        case .turnLimit:
            (symbol, title) = ("clock.badge.exclamationmark", String(localized: "Turn Limit Reached", bundle: .module))
            message = String(localized: "The agent used all \(String(caps.maxTurns)) turns without finishing a successful build.", bundle: .module)
        case .refused(let category):
            (symbol, title, detail) = ("hand.raised.fill", String(localized: "Request Declined", bundle: .module), category)
            message = String(localized: "The agent declined to build this app.", bundle: .module)
        case .needsKey:
            (symbol, title, action) = ("key.fill", String(localized: "API Key Needed", bundle: .module), .openSettings)
            message = String(localized: "The provider didn't accept the saved key. Check it in Agent Settings, then try again.", bundle: .module)
        case .missingKey:
            (symbol, title, action) = ("key.fill", String(localized: "API Key Needed", bundle: .module), .addKey)
            message = String(localized: "Add an API key to use the agent.", bundle: .module)
        case .apiError(let text):
            (tone, symbol, title, detail) = (.failure, "exclamationmark.triangle.fill", String(localized: "API Error", bundle: .module), text)
            message = String(localized: "The request to the provider failed.", bundle: .module)
        case .buildUnavailable(let reason):
            if let unrunnable = AgentUnrunnableBuild.detail(in: reason) {
                (symbol, title, detail) = ("hammer", String(localized: "Couldn't Load", bundle: .module), unrunnable)
                message = String(localized: "It compiled, but the result couldn't be signed or loaded, so the agent stopped.", bundle: .module)
            } else {
                (symbol, title, detail) = ("hammer", String(localized: "Couldn't Build", bundle: .module), reason)
                message = String(localized: "The compiler couldn't run, so the agent stopped.", bundle: .module)
            }
        case .cancelled:
            (tone, symbol, title) = (.neutral, "stop.circle", String(localized: "Cancelled", bundle: .module))
            message = String(localized: "The run was stopped. Files written so far are in the project.", bundle: .module)
        case .endedWithoutBuild:
            (symbol, title) = ("questionmark.circle", String(localized: "Stopped Without a Build", bundle: .module))
            message = String(localized: "The agent finished without building its latest changes.", bundle: .module)
        case .answered:
            (tone, symbol, title) = (.neutral, "text.bubble", String(localized: "Answer", bundle: .module, comment: "Card title: the agent answered a question"))
            message = String(localized: "No files were changed.", bundle: .module)
        case .newChatNeeded:
            (tone, symbol, title, offersNewChat) = (.failure, "arrow.triangle.2.circlepath", String(localized: "Start a New Chat", bundle: .module), true)
            message = String(localized: "The provider rejected part of this conversation, so it can't be continued. Start a new chat to keep going.", bundle: .module)
        case .contextFull:
            (tone, symbol, title, offersNewChat) = (.failure, "text.badge.xmark", String(localized: "Chat Too Long", bundle: .module), true)
            message = AgentRunner.contextFullMessage
        }
        self.offersNewChat = offersNewChat
        self.tone = tone; self.symbol = symbol; self.title = title; self.message = message
        self.detail = detail; self.diagnostics = diagnostics; self.action = action; self.launches = launches
    }
}
