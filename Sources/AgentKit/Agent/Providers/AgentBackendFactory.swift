import Foundation

/// Picks the backend for a model: its provider's wire format, endpoint and key, behind retry. Reads only the model's
/// own provider's key, so a key can only ever go to its own provider's host.
public enum AgentBackendFactory {
    public enum Failure: Error, Equatable, Sendable {
        /// No key for the model's provider.
        case missingKey(ModelProvider)
        /// A `.custom` model, but no custom endpoint is configured.
        case noCustomEndpoint
        /// The custom endpoint's URL fails `EndpointURLValidator`.
        case invalidEndpoint
    }

    /// The backend for `model`. `keys` is asked only for the model's own provider; a custom endpoint may have an empty
    /// key (a local server). Throws a `Failure` rather than returning a backend that would fail on its first request.
    public static func make(model: AgentModel, keys: (ModelProvider) -> String?, custom: CustomEndpointConfig?,
                            transport: any HTTPTransport) throws(Failure) -> any AgentBackend {
        let key = keys(model.provider)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let inner: any AgentBackend
        switch model.provider {
        case .anthropic:
            inner = ClaudeBackend(apiKey: try required(key, .anthropic), model: model, endpoint: .anthropic, transport: transport)
        case .deepseek:
            inner = ClaudeBackend(apiKey: try required(key, .deepseek), model: model, endpoint: .deepSeek, transport: transport)
        case .openai:
            inner = OpenAIChatBackend(apiKey: try required(key, .openai), model: model, endpoint: .openAI, transport: transport)
        case .openrouter:
            inner = OpenAIChatBackend(apiKey: try required(key, .openrouter), model: model, endpoint: .openRouter,
                                      transport: transport)
        case .custom:
            guard let custom else { throw .noCustomEndpoint }
            guard custom.isValid else { throw .invalidEndpoint }
            inner = switch custom.format {
            case .claudeMessages:
                ClaudeBackend(apiKey: key, model: model, endpoint: .custom(custom.baseURL), transport: transport)
            case .openAIChat:
                OpenAIChatBackend(apiKey: key, model: model, endpoint: .custom(custom.baseURL), transport: transport)
            }
        }
        return RetryingBackend(inner: inner)
    }

    private static func required(_ key: String, _ provider: ModelProvider) throws(Failure) -> String {
        guard !key.isEmpty else { throw .missingKey(provider) }
        return key
    }
}
