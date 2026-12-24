# Tools and Tool Policy

What the model can call, how a call is checked, and how an app narrows the set.

## Overview

The model works through tools. ``AgentTools`` holds the table every tool is generated from: its name, description and parameter schema. The same table drives validation, so the schema the model sees and the check on its input can't drift apart.

### What the tools cover

| Area | Tools |
| --- | --- |
| Project files | `list_files`, `read_file`, `write_file`, `edit_file`, `delete_file`, `grep_files` |
| Build and run | `build`, `run`, `test` |
| Assets and attachments | `write_asset`, `download_asset`, `view_attachment`, `add_to_app` |
| Packages | `add_package`, `remove_package` |
| Web | `read_page`, `web_search` |
| Project settings | `set_app_icon`, `rename_app`, `set_build_setting`, `update_notes` |
| Reference | `design_guide`, `apple_docs` |
| The user | `ask_user`, `request_network_access` |

`web_search` is offered only when a web search is configured, and `build`, `run` and `test` are left out of a build that can't compile (the system prompt says so). ``AgentTools/specs(webSearch:buildAvailable:identity:)`` returns the list for those two conditions.

### How a call is checked

``ToolValidator/validate(name:input:offering:)`` turns the model's JSON into a typed ``ToolCall``, or a ``ToolInputError`` whose message goes straight back to the model so it can correct itself. A call that passes is then run by the project's tool executor against the project's files, assets and packages. File names, asset paths and web addresses are checked before anything is touched.

### Narrowing the tools with a policy

A ``ToolPolicy`` limits what one app's runs may do. The default offers every tool and adds no limit, which is the general agent's behaviour.

```swift
let policy = ToolPolicy(
    offered: ["list_files", "read_file", "write_file", "edit_file", "build", "run"],
    refusesUnoffered: true,
    readOnlyPathPrefixes: ["Tests/"],
    maxAddressBytes: 200
)
```

- ``ToolPolicy/offered`` is the set of tool names to offer, or `nil` for all of them. It only filters. It can't add a tool, change the order or make one strict.
- ``ToolPolicy/refusesUnoffered`` refuses a call to a known tool that isn't offered before it runs. Without it, the model may still call any tool the app knows.
- ``ToolPolicy/readOnlyPathPrefixes`` lets the file tools read files under a prefix such as `Tests/` but never write, edit or delete them.
- ``ToolPolicy/maxAddressBytes`` caps the length of a web address that `read_page`, `download_asset` and `add_package` accept. Whoever runs the server sees the address, so a cap makes leaking data out through one slow.
- ``ToolPolicy/staleness`` is a ``StalenessRules`` value that says which effects leave the last build stale, so the run must build again before it may end with an answer.

Pass the policy to ``AgentChat`` as `policy:`. The chat builds the prompt prefix with it, and a thread keeps working under the policy of the app that opens it, not the one it started under.

### The strict-tool limit

For providers that use the Claude Messages format, tools that carry nested or constrained input are sent as *strict* tools, whose input the API guarantees matches the schema. The API allows at most 20 strict tools in a request and refuses a request that has more. Two further limits apply to the strict schemas together: 24 optional parameters and 16 union-typed parameters.

AgentKit keeps within these on its own. ``AgentTools`` ranks its strict candidates, and when a request's schemas exceed the budgets the lowest-ranked tools are sent as ordinary tools (their input is validated on the app's side anyway). A policy can only remove tools, so it can't push a request over the cap.

An app that supplies its own prefix, with tools of its own, can. Run the policy through ``StrictToolCheck`` in your tests:

```swift
import Testing
import AgentKit

@Test func policyFitsTheProvidersLimits() {
    #expect(StrictToolCheck.problems(for: myPolicy).isEmpty)
}
```

``StrictToolCheck/problems(for:)`` checks every tool list the build can offer (with and without web search, with and without a compiler) and describes anything that is over a limit or that would make a tool strict that isn't strict without the policy. The cap itself is ``StrictToolCheck/maxStrictTools``.

### A custom prefix

``AgentPrefix`` is the system prompt and tool list a new thread starts with. ``AgentPrefix/current(webSearch:buildAvailable:build:prompt:policy:identity:)`` builds the default one from an ``AgentPromptConfig``, a policy and the app's names. An app that passes its own `prefix:` closure to ``AgentChat`` replaces it wholesale. The tools such a prefix offers aren't filtered by the policy, so build the closure with the same `policy:` and `identity:`. With ``ToolPolicy/refusesUnoffered`` set, a call to a tool the policy doesn't offer is still refused, even when the prefix holds it.
