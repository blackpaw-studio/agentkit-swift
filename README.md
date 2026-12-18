# AgentKit

The AI agent behind [Appwright](https://github.com/blackpaw-studio/appwright), as a Swift package: the agent
loop, the model providers (Anthropic, OpenAI-compatible and the rest), threads and settings, the tools and
their checks, attachments, assets, web pages and search, Swift packages, tests, and the project files the
tools work on.

Licensed AGPL-3.0-only (see LICENSE and NOTICE).

## Products

- `AgentKit`: the agent and its tools.
- `AgentActivityModel`: the Live Activity state, for an app and its widget extension.

## Using it in an app

The app supplies what differs between apps. Defaults reproduce Appwright's.

- `AgentIdentity`: app name, link scheme and host, log subsystem, web User-Agent, Keychain service names.
- `AgentPromptConfig`: the system prompt, the build-unavailable note, the no-images line and the seed lead.
- Behaviour stays injected: building (`AgentBuilding`), packages (`AgentPackageManaging`), symbol lookup, the
  test run and the package compile step (`PackageModuleArguments`).

```swift
let identity = AgentIdentity(appName: "MyApp", linkScheme: "myapp", logSubsystem: "com.example.myapp",
                             webUserAgent: "MyApp/1", keychainServicePrefix: "com.example.myapp")
let chat = AgentChat(store: store, projectID: id, builder: builder, isKnownSymbol: isKnown,
                     backend: makeBackend, identity: identity, prompt: AgentPromptConfig())
```

Apps import `AgentKit` explicitly; nothing is re-exported.

## Tests

`swift test`. Goldens under `Tests/AgentKitTests/Fixtures` pin the tool list, the encoded requests and the
prompt; re-record one only for a deliberate change with `GOLDEN_RECORD=1 swift test --filter <suite>`.

`docs/moved-files.txt` maps every file to where it lived in Appwright.
