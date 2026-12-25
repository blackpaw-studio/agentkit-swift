# Changelog

## 0.5.0 (unreleased)

### Added

- `AgentKitBuild`, a library product: what an app that builds and runs apps on the device needs around its compiler. It came from the `EditRunKit` package that two apps each had a copy of.
- `AgentKitGuestCapture`, a library product: C code that records a built app's output, crashes and hangs.
- `AgentUnrunnableBuild`, for a build that compiled but could not be loaded. The run then reads "Couldn't Load" instead of blaming the compiler.
- `EvalRunner` takes `prompt:` and `identity:`.
- `AgentPrompt.system` takes `externalAccessory:`, off by default, for a host that merges a project's Info.plist into the app it runs and lets the agent edit it: the agent is then offered the ExternalAccessory framework. Code that names the function as `AgentPrompt.system(webSearch:build:)` without calling it needs a closure instead; calls are unchanged.

### Changed

- The default prompt, the `add_package` tool and the error for a newer `Packages.resolved` name the app in `AgentIdentity` instead of always saying Appwright. `AgentChat` uses its own `identity:`. `AgentPrefix.current`, `AgentTools.specs`, `PackageSetup`, `PackageManager`, `PackagesResolved.load(from:)` and `URLSessionDocsFetcher` now take one too: pass yours. Without it they say Appwright, as before. A chat keeps the prompt it started with.
- Requests for Apple's documentation send `AgentIdentity.webUserAgent`. `URLSessionDocsFetcher.userAgent` is gone.
- `GuestFrameworks.notificationsNote` is `notificationsNote(appName:)`.
- `PackagesResolvedError.newerVersion(_:)` is `newerVersion(_:appName:)`.
- Text about a missing SDK, missing test support, the custom endpoint and the web search key, and the error when the agent tries to change the SDK with `set_build_setting`, no longer describe one app's settings screens.

### Fixed

- The agent's own edits are no longer reported as the user's after the app is killed.
- Undo leaves the source files that `ToolPolicy.readOnlyPathPrefixes` protects as they are, as it did for tests and root files. It used to put them back too, and the user's edits to them were lost. The rules in force at the time of the Undo decide, so a file that is no longer protected is restored like any other. A protected source that is gone comes back only if the Undo removes a source the checkpoint doesn't list, since that may be the same file renamed.
- After an Undo, the agent is told what the user changed in the files it left alone.
- A cancelled run no longer starts a file search.
- The text about Undo says that it only takes back files the agent can change.
- A cancelled SDK download could wait forever.
- Resuming an SDK download while its cancel was still deleting files could show the SDK as missing during the download, or lose the tap. The new download now waits for the cancel and then starts from zero.
- A resumed SDK download now checks its finished files against the current index, and downloads again what differs.
- The sweep of abandoned app snapshots no longer removes one that is still being made.
- A built app's crash record no longer waits for its other threads to stop printing, and much less of what they print after the crash gets into the log.
- When several threads of a built app crash at once, the first crash is recorded whole, and the app ends with that crash's signal. Its record used to be cut short.
- A stack overflow on a background thread always ends a built app. In a function with a large stack frame it could leave the app running, with that thread spinning.
- `osw_capture_install` leaves stdout and stderr alone when it can't start the thread that reads them. The app used to block after printing about 64 KB.

### Faster

- Replacing, loading and restoring a project, and finding `@main` in its sources.

### Moving from EditRunKit

This is for an app that used its own copy of `EditRunKit`. The two copies differed, so the last group applies to only one of them.

#### Package and names

| Before | Now |
|---|---|
| `import EditRunKit` | `import AgentKitBuild` |
| The `GuestCapture` C target | the `AgentKitGuestCapture` product |
| `EditRunKit`'s resource bundle | `AgentKit_AgentKitBuild.bundle` |
| Index files your app shipped | In the package: `SDKCatalog.bundledIndexURL(for:)` |

#### Make a `BuildHost`

The app's names are no longer built in, and no `host:` has a default. Make one `BuildHost`, and give its `agentIdentity` to AgentKit's `identity:` parameters.

`CertificateCallback.defaultScheme` is gone; the scheme is `host`'s. Where you passed `identity:` or `callbackScheme:`, pass `host:`.

#### Initializers that now take `host:`

| Type | Now |
|---|---|
| `AgentBackgroundCoordinator` | `init(projectID:projectName:symbol:tintHex:host:scheduler:…)` |
| `AgentKeySetupState` | `init(settings:host:chatProvider:)` |
| `CertificateImportGate` | `init(store:host:now:window:)`, was `…window:callbackScheme:` |
| `ClangRuntimeStore` | `init(bundled:cache:host:)` |
| `GuestInstaller` | `init(root:host:fileManager:)` |
| `GuestNotificationScheduler` | `init(center:host:)` |
| `ImportContext` | `init(name:fallbackName:host:origin:limits:defaultSDKVersion:)` |
| `IncomingP12Router` | `init(ownedFolders:host:read:remove:)` |
| `PreviewCrashMarker` | `init(file:host:isInBackground:)` |
| `ProjectIconLoader` | `init(directory:host:)` |
| `ProjectImportModel` | `init(importer:host:fetchGitHub:resolvePackages:…)` |
| `RunLinkRouter` | `init(host:)` |
| `SDKLibrary` | `init(catalog:locator:buildPlatform:defaults:host:sdkName:…)` |
| `SDKSetupModel` | `init(pin:testingPin:locator:session:host:requests:…)` |
| `SigningCertificateValidator` | `init(host:read:)` |
| `ToolchainLayout` | `init(resources:frameworks:sdks:runtimeCache:host:testingPin:)` |

#### Functions that now take `host:`

| Type | Now |
|---|---|
| `AppIconImage` | `normalize(_:host:limit:)`, `icon(_:host:)`, `thumbnail(_:maxPixels:host:)`, `png(_:pixels:host:)`, `scaled(_:pixels:host:)` |
| `CertificateCallback` | `importURL(for:host:)`, `parse(_:host:)` |
| `GuestNotificationPlan` | `make(content:projectID:host:)` |
| `GuestTestMain` | `source(host:)` |
| `MissingSDKPrompt` | `resolve(projectVersion:installed:catalog:defaultVersion:host:sdkName:)` |
| `ProjectAppIcon` | `load(in:host:)` |
| `ProjectImporter` | `resolvePackages(_:source:store:host:progress:)` |
| `ProjectStore` | `buildInputs(for:host:sources:pins:infoPlist:)` |
| `ProjectZipExtractor` | `extract(zip:to:host:limits:)` |
| `RunLink` | `url(projectID:host:)`, `projectID(from:host:)` |
| `SDKProblem` | `download(_:host:)`, `importing(_:version:host:)` |

#### Text and errors

| Before | Now |
|---|---|
| `SDKDownloadError`'s `localizedDescription` and `message` | `message(host:)`. It is no longer a `LocalizedError` |
| `GuestNotifyError.message` | `message(host:)` |
| `GuestNotifyReply.encoded()` | `encoded(host:)` |
| `AgentKeySetupCopy.message` | `message(host:)` |
| `ImportReport.plainText` | `plainText(host:)` |
| `ImportReport.KeyDropReason.text` | `text(host:)` |
| `InfoPlistIssue.diagnostic(for:)` | `diagnostic(for:host:)`, also in your own conformances |
| `CertificateCallbackError.wrongScheme` | `wrongScheme(appName:)` |
| `CertificateImportRejection.signerUnavailable` | `signerUnavailable(appName:)` |
| `ClangRuntimeStore.Failure.missing(_:)` | `missing(_:appName:)` |
| `AppIconImageError.unreadable` | `unreadable(appName:)` |
| `ProjectZipError.unsupported(_:)` | `unsupported(_:appName:)` |
| `ImportReport.KeyDropReason.setByAppwright` | `setByHost` |

#### New, and source compatible unless you switch over every case

- `BuildOptions`, taken by `BuildArgs.frontend` and `BuildArgs.link`; `BuildArgs.frontend(…outputs:…)`, one object per source when `threads` is set; `BuildArgsError.outputCount(expected:got:)`.
- `BuildMode.compiles(_:)`.

#### C

`osw_log_entry_kept` takes the subsystems to leave out: `osw_log_entry_kept(subsystem, sender, host_subsystems, host_subsystem_count)`. None is built in, so pass your app's own and your runtime's.

#### What an app keeps

The prompt, the What's New entries and build number, and text about one app are no longer in the package. `WhatsNewFlow` now requires `entries:` and `baselineBuild:`. `StoreCopy.runtimeMissingHint(_:)`, `StoreCopy.exportOpenNote(_:)` and `LaunchBlockedModelText` are gone too: copy the ones you use into your app. See [docs/agentkitbuild-kept-by-apps.md](docs/agentkitbuild-kept-by-apps.md), which also lists what was dropped.

#### If your copy had hot reload (the Ouroboros app's)

- `ToolchainLayout` requires `runtimeCache:`, and reads only compressed compiler runtimes (`libclang_rt.ios.a.lzfse`).
- The package's SDK index files are not the ones that app shipped. An installed SDK now reads as outdated, and the user downloads it once more.
- `BuildArgs.linkDylib` moved to the app's own module. Build it on `BuildArgs.link(…options:)`.
- `StoreCopy.exportLabel(_:)` and `exportTitle(_:)` are the constants `exportLabel` and `exportTitle`. `reinstallHint` is gone.
- `ProjectZipExtractor` leaves out an entry whose path is too long and reports it, instead of refusing the zip. `maxPathBytes` is gone.
- `PreviewPlacement.pauseLength` is `PresentationIdle.pauseLength`.
- `GuestBundleAssembler.Failure.packageResources(bundle:reason:)` is `packageResources(bundle:cause:)`.
- `ExportError.signingFailed` and new `ImportReport` cases: exhaustive switches need them.
- The certificate callback's parameter names are matched ignoring case.
- Keep the Keychain service your app already uses for the certificate. `keychainService(_:)` makes a different name, and the saved certificate would look lost.
