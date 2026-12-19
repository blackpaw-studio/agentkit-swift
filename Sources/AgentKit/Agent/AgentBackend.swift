import Foundation

/// One model provider's side of a conversation: sends the system prompt, messages and tools, streams the reply through
/// `onDelta` and returns the finished turn. ``AgentBackendFactory`` makes the real ones; ``ScriptedBackend`` is the test double.
/// A backend owns its API key, so the key never reaches the chat or the runner.
public protocol AgentBackend: Sendable {
    /// Runs one model turn. Throws what the provider or the network reports; the retry policy sits in a wrapper
    /// (``RetryingBackend``), not here.
    func turn(system: String, messages: [AgentMessage], tools: [ToolSpec],
              onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn

    /// With `dropMismatchedThinking`, the request tells the API to drop thinking blocks it can't verify against the
    /// conversation prefix instead of rejecting it (a thread that already needed that once). Backends that don't
    /// talk to such an API ignore it.
    func turn(system: String, messages: [AgentMessage], tools: [ToolSpec], dropMismatchedThinking: Bool,
              onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn
}

extension AgentBackend {
    public func turn(system: String, messages: [AgentMessage], tools: [ToolSpec], dropMismatchedThinking: Bool,
                     onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn {
        try await turn(system: system, messages: messages, tools: tools, onDelta: onDelta)
    }
}
