# ``AgentKit``

An on-device coding agent for Swift apps: the agent loop, its tools, a file-backed project store, model providers and the policy that limits what a run may do.

## Overview

AgentKit is the agent behind [Appwright](https://github.com/blackpaw-studio/appwright), extracted into a Swift package. A person describes an app in a chat; the agent writes and edits the project's Swift files, builds them, runs the result and reads the diagnostics, until the request is done.

The package is the agent, not an app. The host app supplies what differs between apps: how a project is built, how Swift packages are fetched, which names and prompt the agent uses, and which tools it may call. The defaults reproduce Appwright's behaviour, so a host overrides only what it needs.

The main pieces:

- **The chat and the runner.** ``AgentChat`` owns one conversation for a project, takes a checkpoint before each request and runs the request on an ``AgentRunner``.
- **Tools.** ``AgentTools`` defines what the model can call (read and write files, build, run, add a package, read a web page and so on). ``ToolPolicy`` narrows that set for one app.
- **Projects.** ``ProjectStore`` keeps projects as plain folders on disk. ``AgentSnapshotStore`` keeps checkpoints of them.
- **Providers.** ``AgentBackendFactory`` picks the wire format and host for a model. The user brings their own API key; the package never ships one.

The package has two library products: `AgentKit`, documented here, and `AgentActivityModel`, the Live Activity state for an app and its widget extension. It requires iOS 17 or macOS 14 and Swift 6.4 tooling (Xcode 27 or later).

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:ConfiguringAgentKit>
- ``AgentChat``
- ``AgentRunner``
- ``AgentThread``
- ``AgentRequestSummary``

### Tools and policy

- <doc:ToolsAndToolPolicy>
- ``AgentTools``
- ``ToolSpec``
- ``ToolCall``
- ``ToolValidator``
- ``ToolPolicy``
- ``StalenessRules``
- ``StrictToolCheck``
- ``AgentPrefix``

### App identity and prompt

- ``AgentIdentity``
- ``AgentPromptConfig``
- ``AgentPrompt``

### Host integration

- ``AgentBuilding``
- ``AgentBuildResult``
- ``AgentUnrunnableBuild``
- ``AgentBuildReport``
- ``AgentPackageManaging``
- ``ListedPackages``
- ``PackageFetch``
- ``InstalledPackage``
- ``AgentWeb``
- ``AgentForegroundGate``

### Providers and keys

- <doc:Providers>
- ``ModelProvider``
- ``AgentModel``
- ``ModelMetadataTable``
- ``AgentBackend``
- ``AgentBackendFactory``
- ``HTTPTransport``
- ``URLSessionTransport``
- ``CustomEndpointConfig``
- ``CustomEndpointDraft``
- ``ProvidersSettingsModel``
- ``ModelPickerModel``
- ``ModelListStore``
- ``AgentKeyStoring``
- ``KeyChecking``
- ``KeyScreenKind``
- ``KeyScreenSpec``
- ``KeyScreenBacking``

### Projects and checkpoints

- <doc:ProjectsAndTheProjectStore>
- ``ProjectStore``
- ``Project``
- ``ProjectTemplate``
- ``BuildSettings``
- ``ProjectAssetStore``
- ``ProjectAttachmentStore``
- ``AgentSnapshotStore``
- ``Checkpoint``
- ``AgentSnapshotError``
- ``AgentChatArchive``

### Testing a host

- ``ScriptedBackend``
