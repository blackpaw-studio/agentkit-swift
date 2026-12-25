# Configuring AgentKit for Another App

Replace the names, the prompt, the tool policy and the project rules the defaults take from Appwright.

## Overview

Every default in AgentKit reproduces Appwright's behaviour. A second app changes four things: who the agent says it is (``AgentIdentity``), what it tells the model (``AgentPromptConfig``), what the model may do (``ToolPolicy``) and how its projects and key screens are named. Each is plain data passed in at the point of use, so nothing is global and two configurations can run side by side.

### Identity

``AgentIdentity`` holds the names the agent shows, tells the model and uses: the app's name, the deep-link scheme and host that open a project's agent sheet, the log subsystem, the User-Agent on the agent's own web requests and the Keychain service prefix.

```swift
let identity = AgentIdentity(
    appName: "MyApp",
    linkScheme: "myapp",
    logSubsystem: "com.example.myapp",
    webUserAgent: "MyApp/1",
    keychainServicePrefix: "com.example.myapp"
)
identity.keychainService("anthropic")   // "com.example.myapp.anthropic"
```

The defaults are Appwright's, including its link scheme and Keychain names, so set every field you use. Put no email address in any field: the web User-Agent is sent to other people's servers.

### Prompt

``AgentPromptConfig`` holds the text the agent is given: the system prompt (a closure of whether web search is offered and what the project builds for), the note added when the device can't build yet, the line added for a model that takes no images, and the lead of a seeded chat's first message.

```swift
let prompt = AgentPromptConfig(
    system: { webSearch, build in
        AgentPrompt.system(webSearch: webSearch, build: build) + "\nAlways use SwiftUI."
    },
    seedLead: "Build this app:"
)
```

``AgentPrompt/system(webSearch:build:externalAccessory:)`` is the default; wrap it to add to it, or replace it wholesale. Pass it `externalAccessory: true` to offer the agent the ExternalAccessory framework, but only if your app merges the project's Info.plist into the app it runs and lets the agent edit that file with a ``RootFile``, since the agent has to list the accessory's protocol there. Behaviour the prompt mentions has to exist in the tools you offer, so change the two together.

### Tool policy

``ToolPolicy`` limits the tools offered and what they may touch. ``StalenessRules`` says which tool effects leave the last build stale. ``StrictToolCheck`` checks the result against the provider's strict-tool limits, and belongs in your tests. See <doc:ToolsAndToolPolicy> for each option.

```swift
let policy = ToolPolicy(offered: ["list_files", "read_file", "edit_file", "build"],
                        refusesUnoffered: true,
                        readOnlyPathPrefixes: ["Tests/"],
                        staleness: StalenessRules(buildSettingMakesStale: true))
```

### Passing it to the chat

All three go to ``AgentChat`` at construction:

```swift
let chat = AgentChat(store: store, projectID: id, builder: builder,
                     isKnownSymbol: isKnown, backend: makeBackend,
                     identity: identity, prompt: prompt, policy: policy)
```

What you make outside the chat takes the same `identity:`, and says Appwright without it: ``AgentPrefix/current(webSearch:buildAvailable:build:prompt:policy:identity:)``, ``EvalRunner``, ``PackageSetup`` and ``URLSessionDocsFetcher``.

### Project rules

``ProjectStore`` takes two options for an app that adds its own files to every build or ships its own starter project.

- `reservedFileNames`: file names (compared without case) that no project file may have. The app keeps them for sources it adds to every build, and every name the store accepts is checked against them.
- `suppliedTemplateName`: the app's own name for the `supplied` template, the one whose files come from the app (``ProjectStore/create(name:isAutomaticName:template:files:)`` with `files:`). Projects created that way are saved under this name, and manifests that use it open as supplied. It must not be empty or a built-in template's name; the initializer traps otherwise.

```swift
let store = ProjectStore(root: root,
                         reservedFileNames: ["Runtime.swift"],
                         suppliedTemplateName: "myapp-starter")
```

### Key screens

``KeyScreenSpec/for(_:searchRemove:searchFooter:)`` returns the words and links for one key screen (Anthropic, another provider, or web search). The web-search screen's wording is the part that varies between apps, so it takes the remove-confirmation text and a footer closure given the search host:

```swift
let spec = KeyScreenSpec.for(.braveSearch,
                             searchRemove: "Searching the web will stop working.",
                             searchFooter: { host in "Sent only to \(host)." })
```

Other screens ignore the two parameters. See <doc:Providers> for the rest of key handling.

### Snapshots of a whole project

``AgentSnapshotStore`` keeps checkpoints for the chat, and also supports an app that edits itself and has to put the project back exactly after an interruption.

- ``AgentSnapshotStore/write(to:)`` writes a checkpoint of the whole project, settings and notes included, to a new folder outside the project's own version history.
- ``AgentSnapshotStore/isComplete(_:)`` says whether such a folder still has every part a restore needs. It only looks; it reads the file order and checks the rest are regular files.
- ``AgentSnapshotStore/restoreExactly(from:)`` puts the project back as the folder held it and keeps the folder. It takes no before-restore checkpoint, so running it again after a crash gives the same result and costs no space.

```swift
let snapshots = AgentSnapshotStore(store: store, projectID: id)
let folder = backups.appending(path: "before-edit")
try snapshots.write(to: folder)
// ... apply edits; the process may be killed here ...
if AgentSnapshotStore.isComplete(folder) {
    let order = try snapshots.restoreExactly(from: folder)
}
```

``AgentSnapshotStore/restoreExactly(id:)`` does the same for one of the project's own checkpoints.

### Packages

``AgentPackageManaging`` is what the package tools use. ``ListedPackages`` wraps one so that `list_files` still names a project's packages while adding or removing one fails with a message. Use it for a run that has no package tools. ``PackageFetch`` is the step before an edit's compile that gets back the packages it needs; stopping it, or leaving the app, ends it with `CancellationError` and nothing is compiled afterwards.

```swift
let fetch = PackageFetch { projectID in
    try await restorePackages(for: projectID)   // your package fetch
}
try await fetch.run(for: id)
```
