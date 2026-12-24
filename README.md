# AgentKit

AgentKit is the on-device coding agent loop from [Appwright](https://github.com/blackpaw-studio/appwright), as a Swift package. A person describes an app in a chat. The agent reads and writes the project's Swift files, builds them, runs the result and reads the diagnostics until the request is done.

It covers the agent loop and its tools, a file-backed project store with checkpoints and undo, model providers with bring-your-own-key handling, and a tool policy that limits what a run may do. `AgentKit` does not compile or run anything itself: the host app supplies the build step. The opt-in [`AgentKitBuild`](#agentkitbuild) product has most of the code around that step.

Documentation: <https://blackpaw-studio.github.io/agentkit-swift/documentation/agentkit/> and, for building apps, <https://blackpaw-studio.github.io/agentkit-swift/documentation/agentkitbuild/>

## Requirements

- iOS 17 or macOS 14 and later
- Swift 6.4 tools, Xcode 27 or later (`AgentKit` and `AgentKitBuild` are built in Swift 5 language mode)
- One dependency, [SwiftSoup](https://github.com/scinfu/SwiftSoup), pinned at 2.14.5, which parses the pages `read_page` fetches

## Installation

Add the package at an exact version in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/blackpaw-studio/agentkit-swift.git", exact: "0.4.1"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "AgentKit", package: "agentkit-swift"),
    ]),
]
```

There are five library products:

- `AgentKit`: the agent, its tools, the project store and the providers.
- `AgentActivityModel`: the Live Activity state, for an app and its widget extension.
- `AgentKitUI`: the SwiftUI agent chat (`AgentChatView`, driven by your `AgentChat` through an `AgentChatHost`). iOS only, built in Swift 6 language mode.
- `AgentKitBuild`: what an app that builds and runs apps on the device needs around its compiler. Opt-in; see [below](#agentkitbuild).
- `AgentKitGuestCapture`: C code that records a built app's output, crashes and hangs. It goes in the process that runs the built app.

Import `AgentKit` explicitly where you use it; nothing is re-exported.

Text the user reads is localizable; English is the only language shipped. A host that passes AgentKit errors or titles
to a model sends `message(for: .model)` or `title(for: .model)`, which stay English. See
[docs/localization.md](docs/localization.md).

## AgentKitBuild

`AgentKitBuild` and `AgentKitGuestCapture` are new in 0.5.0, which is not released yet. Until it is, depend on a commit:

```swift
dependencies: [
    .package(url: "https://github.com/blackpaw-studio/agentkit-swift.git", revision: "<commit>"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "AgentKit", package: "agentkit-swift"),
        .product(name: "AgentKitBuild", package: "agentkit-swift"),
    ]),
    // The target that runs built apps, such as an app extension:
    .target(name: "MyRunner", dependencies: [
        .product(name: "AgentKitGuestCapture", package: "agentkit-swift"),
    ]),
]
```

**What it does.** It has the logic, with no views:

- Downloads an iOS SDK from Apple onto the device, with the user's Apple session, or installs one from a zip.
- Plans the compiler and linker command lines for a project.
- Puts the built app bundle together: `Info.plist`, assets and package resources.
- Installs the app where a LiveContainer-based runtime looks for it, and talks to it while it runs: screenshots, UI steps, notifications, tests.
- Imports a project from GitHub or a zip, and exports an `.ipa`. An export can add a project's entitlements, through your signer.
- Imports a signing certificate from SideStore, AltStore or a `.p12` file.

**Opt-in.** An app that depends only on `AgentKit`, `AgentActivityModel` or `AgentKitUI` gets none of it. CI checks this.

**What it adds to your app.** Its code and strings, and about 4 MB of SDK index files in its resource bundle. An index lists where each SDK file sits inside Apple's Xcode download; it holds none of the files. The user downloads the SDK itself: about 385 MB for iOS 27.3, or 417 MB with Swift Testing.

**What you bring.** The package has none of these:

- A Swift compiler and linker that run on the device, with their resource folder and plugins, and the compiler runtime compressed as `libclang_rt.ios.a.lzfse`. The package never runs a compiler; you run the command lines it plans. They are written for Swift compiler `swiftlang-6.4.2.1.9`: arguments for the Swift frontend, without `-frontend`, and for an `ld64.lld`-style linker, without the program name. AgentKit's `DiagnosticsParser` reads the compiler's output.
- A runtime extension that loads and runs the built app, and the code inside it that answers the host app. See [what stays with each app](docs/agentkitbuild-kept-by-apps.md).
- A code signer. The package checks a signing certificate and signs an export through closures you give it: `SigningCertificateValidator(host:read:)` and `ExportSigning`.
- The Keychain code: `KeychainItems` is a protocol you implement over `SecItem`.
- The screens.
- A `BuildHost`: your app's name, URL scheme, log subsystem and the other names it goes by. There are no defaults.

**Platforms.** iOS 17 and macOS 14, as for the rest of the package. The tests run on macOS, and CI also builds for the iOS Simulator. Neither product has been tested on a physical device from this package: check the SDK download, certificate signing and crash capture on one.

The [getting-started article](https://blackpaw-studio.github.io/agentkit-swift/documentation/agentkitbuild/gettingstarted) has the code, and [Samples/BuildApp](Samples/BuildApp) builds it. To work on your app and this package together, see [docs/local-override.md](docs/local-override.md). [CHANGELOG.md](CHANGELOG.md) lists what differs from the `EditRunKit` package this code came from.

## Quick start

```swift
import AgentKit
import Foundation

struct MyBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult {
        .unavailable("This device can't build yet.")   // call your compiler here
    }
}

struct UnavailableBackend: AgentBackend {
    let reason: any Error
    func turn(system: String, messages: [AgentMessage], tools: [ToolSpec],
              onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn {
        throw reason
    }
}

@MainActor
func firstRequest(apiKey: String) async throws {
    let store = ProjectStore(root: URL.documentsDirectory.appending(path: "Projects"))
    let project = try store.create(name: "Tally", template: .blank)
    let chat = AgentChat(
        store: store, projectID: project.id, builder: MyBuilder(),
        isKnownSymbol: { _ in true },
        backend: { model in
            do {
                return try AgentBackendFactory.make(model: model, keys: { _ in apiKey }, custom: nil,
                                                    transport: URLSessionTransport())
            } catch {
                return UnavailableBackend(reason: error)
            }
        })
    let summary = try await chat.send("Build a tally counter with a reset button.",
                                      model: "claude-sonnet-5-5", provider: .anthropic)
    print(summary.outcome, summary.filesChanged)
}
```

`AgentChat` keeps the conversation, takes a checkpoint of the files before each request and runs the request on an `AgentRunner`. `chat.undo()` puts the files back.

## Key concepts

**The agent.** `AgentChat` is one conversation for one project. `AgentRunner` drives a single request: a model turn, the tool calls it asks for, a build, and a fix, until it ends with an `AgentRunner.Outcome`. The agent can stop to ask the user a question; the chat holds the request until you pass the answers to `answer(_:)`.

**Tools.** `AgentTools` defines what the model may call: reading, writing and editing files, building and running the app, assets, Swift packages from GitHub, web pages and search, and a few reference tools. `ToolValidator` checks every call before anything runs.

**The tool policy.** A `ToolPolicy` narrows the tools for one app: which tool names are offered, whether a call to an unoffered tool is refused, path prefixes (such as `Tests/`) that are read-only, a cap on web address length, and which effects leave the last build stale. For Claude-format requests the API allows at most 20 strict tools; AgentKit stays within that itself, and `StrictToolCheck.problems(for:)` checks a policy against it in your tests.

**Identity and prompt.** `AgentIdentity` holds the names an app gives the agent: its name, link scheme, log subsystem, web User-Agent and Keychain service prefix. `AgentPromptConfig` holds the system prompt and the other instructions. The defaults are Appwright's, so a second app sets its own.

**Providers and bring-your-own-key.** AgentKit ships no key and runs no server. `AgentBackendFactory` builds the backend for a model's provider (Anthropic, OpenAI, DeepSeek, OpenRouter or a custom endpoint), reads only that provider's key, and wraps it in retry with backoff. The host stores the keys, behind `AgentKeyStoring`. A key is only ever sent to its own provider's host.

**Projects.** `ProjectStore` keeps each project as a folder on disk. `AgentSnapshotStore` keeps the checkpoints behind undo and restore. An app can opt in to a few other files at a project's root with `ProjectStore(root:rootFiles:)`: the agent's file tools take the editable text ones by their exact names, and checkpoints cover them all.

## Consumers

- [Appwright](https://github.com/blackpaw-studio/appwright), where the package was extracted from.

## Development

`swift build` and `swift test`. Goldens under `Tests/AgentKitTests/Fixtures` pin the tool list, the encoded requests and the prompt; re-record one only for a deliberate change with `GOLDEN_RECORD=1 swift test --filter <suite>`.

`scripts/build-docs.sh` builds the documentation site locally (macOS with Xcode). `docs/moved-files.txt` maps the files of `AgentKit` and `AgentActivityModel` to where they lived in Appwright, and `docs/agentkitbuild-moved-files.tsv` does the same for `AgentKitBuild` and `AgentKitGuestCapture`.

## License

Apache-2.0. See `LICENSE` and `NOTICE`. Version 0.1.0 was published under AGPL-3.0-only; later versions are Apache-2.0.

## Contributing

Bug reports and questions go in [GitHub issues](https://github.com/blackpaw-studio/agentkit-swift/issues). To send a change, see [CONTRIBUTING.md](CONTRIBUTING.md).
