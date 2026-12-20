# Getting Started

Add AgentKit to an app and run a first request.

## Overview

An agent run needs four things from the host: a place to keep projects, a way to build them, a model provider with the user's key, and the app's own identity. This article wires each in turn and sends one request.

### Add the package

AgentKit requires Swift 6.4 or later (Xcode 27 or later), iOS 17 or macOS 14.

Pin an exact version in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/blackpaw-studio/agentkit-swift.git", exact: "0.2.1"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "AgentKit", package: "agentkit-swift"),
    ]),
]
```

Import it explicitly wherever you use it: `import AgentKit`. Nothing is re-exported.

### Keep projects in a store

``ProjectStore`` is rooted at a folder you choose. Each project is a subfolder named by its UUID, holding the Swift files, a `project.json` manifest and the agent's thread.

```swift
import AgentKit
import Foundation

let store = ProjectStore(root: URL.documentsDirectory.appending(path: "Projects"))
let project = try store.create(name: "Tally", template: .blank)
```

### Say how to build

The agent calls `build` and `run`, so the host supplies an ``AgentBuilding``. A host without a compiler can answer with ``AgentBuildResult/unavailable(_:)``, and the run carries on without building.

```swift
struct MyBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult {
        .unavailable("This device can't build yet.")
    }
}
```

### Pick a backend for each model

``AgentChat`` asks for a backend whenever it needs one for a model. ``AgentBackendFactory`` returns the right one for the model's provider and reads only that provider's key, so a key can only go to its own host. It throws when the key is missing, so a host usually turns the failure into a backend that reports it on the first turn:

```swift
struct UnavailableBackend: AgentBackend {
    let reason: any Error
    func turn(system: String, messages: [AgentMessage], tools: [ToolSpec],
              onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn {
        throw reason
    }
}

@MainActor
func makeBackend(for model: AgentModel, key: String?) -> any AgentBackend {
    do {
        return try AgentBackendFactory.make(model: model, keys: { _ in key }, custom: nil,
                                            transport: URLSessionTransport())
    } catch {
        return UnavailableBackend(reason: error)
    }
}
```

The `keys` closure is the only place a key is read. See <doc:Providers> for where keys live and how a custom endpoint is configured.

### Create the chat and send a request

```swift
@MainActor
func firstRequest(store: ProjectStore, projectID: UUID, apiKey: String) async throws {
    let identity = AgentIdentity(appName: "MyApp", linkScheme: "myapp", logSubsystem: "com.example.myapp",
                                 webUserAgent: "MyApp/1", keychainServicePrefix: "com.example.myapp")
    let chat = AgentChat(store: store, projectID: projectID, builder: MyBuilder(),
                         isKnownSymbol: { _ in true },
                         backend: { makeBackend(for: $0, key: apiKey) },
                         identity: identity, prompt: AgentPromptConfig())
    let summary = try await chat.send("Build a tally counter with a reset button.",
                                      model: "claude-sonnet-5-5", provider: .anthropic)
    print(summary.outcome, summary.filesChanged)
}
```

``AgentChat/send(_:attachments:model:provider:)`` takes a checkpoint of the project's files, runs the request to completion and returns an ``AgentRequestSummary``. If the agent asks the user a question, the chat holds the request until you pass the answers to ``AgentChat/answer(_:)``. ``AgentChat/undo()`` puts the files back to how they were before the last request.

The `isKnownSymbol` closure says whether the device has an SF Symbol of a given name, so the agent can be told when it picks one that doesn't exist. A host typically answers it with `UIImage(systemName:)`.

### Where to go next

- <doc:ConfiguringAgentKit> to change the names, the prompt and the tools for your own app.
- <doc:ToolsAndToolPolicy> for what the agent can do and how a policy limits it.
- <doc:ProjectsAndTheProjectStore> for the on-disk layout and checkpoints.
