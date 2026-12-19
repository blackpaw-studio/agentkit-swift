# Providers

Choose a model, back it with the user's own API key, and point the agent at a custom endpoint.

## Overview

AgentKit has no server of its own and ships no key. The user brings a key for the provider they want, the host app stores it, and the agent's requests go from the device straight to that provider.

### Providers and wire formats

``ModelProvider`` names who serves a model: `anthropic`, `openai`, `deepseek`, `openrouter` or `custom`. The provider decides the wire format and host. The agent speaks two formats, ``WireFormat``:

- **Claude Messages**, for Anthropic, DeepSeek and a custom endpoint set to that format.
- **OpenAI Chat Completions**, for OpenAI, OpenRouter and a custom endpoint set to that format.

``AgentBackendFactory/make(model:keys:custom:transport:)`` builds the backend for a model. The result is wrapped in a ``RetryingBackend`` that retries rate limits, overload and dropped connections with backoff.

```swift
let model = ModelMetadataTable.resolve(provider: .openai, id: "gpt-5")
let backend = try AgentBackendFactory.make(model: model,
                                           keys: { provider in loadKey(for: provider) },
                                           custom: nil,
                                           transport: URLSessionTransport())
```

The factory reads only the key of the model's own provider, so a key can only ever be sent to its own host. It throws ``AgentBackendFactory/Failure`` when that key is missing, or when a custom model has no endpoint or an invalid one.

### Models

An ``AgentModel`` carries what the runner reads: the context window, prices, whether it takes images and whether it reasons. Providers' model lists mostly carry IDs only, so ``ModelMetadataTable/resolve(provider:id:listEntry:)`` fills in the rest from a table keyed by ID prefix. A model it doesn't know gets a default window, no image support and no price. An unpriced model's turns are unpriced, and it can't run an eval.

``ModelListStore`` caches each endpoint's model list on disk and keeps serving an old list when a refresh fails, so the pickers still work offline. ``ModelPickerModel`` groups the models of every provider that has a key.

### Keys

AgentKit never persists a key itself. The host backs ``AgentKeyStoring`` with the Keychain (see ``AgentIdentity/keychainService(_:)`` for the service name) and passes a lookup into the factory.

- ``KeyChecking`` checks a key against the API. ``StoreKeyChecker`` does it by fetching the provider's model list, so a passing check also caches the list.
- ``ProvidersSettingsModel`` is the settings model for OpenAI, DeepSeek, OpenRouter and the custom endpoint: each key, its check and status. Keys pass straight through to their stores; none is held in the model.
- ``KeyScreenSpec`` and ``KeyScreenBacking`` describe a key screen's wording and what drives it, so the five screens (Anthropic, the three other keyed providers and web search) share one view. See <doc:ConfiguringAgentKit> for how an app words the web-search screen.

### A custom endpoint

A custom endpoint is any server that speaks one of the two formats. ``CustomEndpointDraft`` is the form as typed, and ``CustomEndpointDraft/validated()`` turns it into a ``CustomEndpointConfig`` or one message per bad field. The base URL goes through ``EndpointURLValidator``: `https` anywhere, plain `http` only to this device or a private network address, and no credentials, query or fragment in the URL, so a key never crosses the internet in the clear.

```swift
let draft = CustomEndpointDraft(name: "Home server", url: "http://192.168.1.20:8080/v1",
                                format: .openAIChat, modelID: "qwen3-coder", contextWindow: "128000")
if case .success(let config) = draft.validated() {
    let model = config.model
}
```

Only the endpoint's settings are stored through ``CustomEndpointStoring``. Its key goes through the same key store as any other.

### Tests without a network

``ScriptedBackend`` replays a fixed list of turns and records the requests it got, so a test can drive a whole chat without a network. Give ``AgentBackendFactory`` or your own ``HTTPTransport`` a fake when you need to test the wire format.
