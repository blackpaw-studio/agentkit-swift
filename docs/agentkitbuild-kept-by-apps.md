# AgentKitBuild: what stays with each app

`AgentKitBuild` and `AgentKitGuestCapture` came out of the `EditRunKit` package that [Appwright](https://github.com/blackpaw-studio/appwright) and [Ouroboros](https://github.com/blackpaw-studio/ouroboros) each had a copy of. This page lists what an app keeps for itself, what was left behind, and the file formats that the package shares with the code each app keeps.

## Kept by each app

| What | Why |
|---|---|
| The names in `BuildHost`, and the Keychain code | Links, logs and saved keys belong to one app. |
| The system prompt and agent instructions (`AgentPromptConfig`) | They describe the app the agent works in. |
| The code signer | The package checks a certificate and signs an export through closures the app gives it (`SigningCertificateValidator`, `ExportSigning`). |
| The screens, and code that needs UIKit | The package has the models behind them, not the views. |
| The runtime that loads a built app, and its app extension | It is embedded in each app and signed with it. |
| The code that runs inside a built app: screenshots, UI steps, the notification and log hooks | It is built into that runtime. See the file protocol below. |
| The compiler, the linker, and the scripts that bundle them (including compressing the compiler runtime) | Each app ships its own toolchain. |
| Tools that make SDK indexes and SDK zips | They run on a Mac, not on the device. |
| What's New entries and the build number before which there are none | `WhatsNewFlow` takes them as `entries:` and `baselineBuild:`. |
| Text about one app only, such as how it is installed, or why its runtime refused to start | Only that app can say it correctly. |
| Advice after a failed certificate import, such as "import a .p12 file instead" | It depends on what the app's own settings offer. |
| Hot reload | One app uses it. Its types moved to that app's own module. |

## Not carried over

These were in one of the old packages and are not in this one:

- Saving a copy of an installed app anywhere but `Pristine/` (`takeSnapshot(of:in:bundleId:)`, `snapshot(in:bundleId:)`, `removeSnapshot(_:)`). Use the `Pristine` copy that `GuestInstaller` keeps.
- `GuestSession.Event.refused`, `GuestSession.State.acceptsDrawn(build:)` and `ProjectLaunchClaims.isPending(generation:)`. No app needs them now.
- `StoreCopy.reinstallHint`, `runtimeMissingHint` and `exportOpenNote`. `exportLabel` and `exportTitle` are now constants that don't name a store.
- Warm-up builds (`BuildMode.warmUp`, `WarmUp`, `WarmUpMarker`). Their one user is gone.
- `RecoveryFile`, `GateRecord.Cache` and `AgentIdentity.ouroboros`. The last is one app's `AgentIdentity`, which that app now makes through its `BuildHost`.
- An executable that fetched an SDK end to end, used by one app's scripts.

The types below went with features that were deleted from one app, or that moved out of the package:

**Photo attachments on the old calculator’s edit requests; nothing else sends them.** `PhotoDownscaler`, `RequestAttachments`, `RequestAttachments.Failure`.

**Checked that an app running inside the old calculator app couldn’t reach its data; nothing else used it.** `EditLifecycle.SendStep`, `IsolationCheck`, `IsolationCodes`, `IsolationOutcome`, `IsolationCopy`, `IsolationGate`, `IsolationReport`.

**Used only by the old calculator app.** `AIReason`, `AnswerPresentation`, `AnswerPresentation.Stage`, `AwayMark`, `CompileMarker`, `CompileMarker.Death`, `CompileMarker.Kind`, `CompileMarker.Token`, `CrashRules`, `CrashRules.Verdict`, `GoBackRule`, `LeftVersion`, `NetworkHint`, `NetworkUse`, `OpenQuestion`, `OpenQuestion.Kind`, `OpenQuestion.Row`, `OuroborosRequest`, `OutsideContent`, `OutsideContent.Download`, `OutsideContent.Package`, `OutsideContent.Page`, `OutsideContentSwitch`, `OutsideContentSwitch.Outcome`, `PendingQuestion`, `PlainReason`, `ResetRule`, `RunFolders`, `ScrubMap`, `ScrubMap.Outcome`, `SetupGate`, `SetupGate.FirstBuild`, `SetupGate.Inputs`, `SetupGate.Step`, `StepOneJournal`, `StepOneJournal.Phase`, `StripWindow`.

**Old calculator’s launch decisions.** `BootFacts`, `BootFacts.App`, `BootFacts.Installed`, `BootFacts.Journal`, `BootFacts.Saved`, `BootFacts.Target`, `BootPlan`, `BootStep`, `BootStep.AppOrigin`, `BootStep.Lineage`, `RecoveryNotice`.

**Old calculator’s files on disk.** `CalculatorDisk`.

**Old calculator’s install state.** `CalculatorInstallation`, `CalculatorInstallation.State`.

**Installs the old calculator’s starting source.** `CalculatorSeed`, `CalculatorSeed.File`.

**History screen records of the old calculator’s edits.** `AttemptLog`, `AttemptLog.Ending`, `RecoveredAttempt`, `ChangeLogEntry`, `ChangeLogOutcome`, `ChangeLogPicture`, `ChangeLogQuestion`, `ChangeLogSummary`, `ChangeLogRecorder`, `ChangeLogIO`, `ChangeLogStore`.

**Module-cache check for the old calculator’s builds.** `CompilerCache`, `CompilerCache.NotAModuleCache`.

**Old calculator’s edit session, journal and wording; OuroborosCore has its own.** `EditCopy`, `EditPillContent`, `EditJournal`, `EditJournal.Kind`, `EditJournal.Phase`, `EditJournalError`, `EditJournalIO`, `EditJournalStore`, `EditLifecycle`, `EditLifecycle.InterruptedPromptChange`, `EditRequestGate`, `EditSession`, `EditSession.Activity`, `EditSession.AfterRestore`, `EditSession.EditID`, `EditSession.Effect`, `EditSession.Event`, `EditSession.Failure`, `EditSession.Phase`, `EditSession.Step`, `EditStatus`, `EditStatus.Action`, `EditStatus.Tone`.

**Old calculator’s notes from its speed and memory tests.** `GateNote`, `GateNote.Kind`, `GateNoteKeeper`, `GateNoteStore`.

**Old calculator’s log of its speed and memory tests.** `GateLog`, `GateLog.Summary`, `GateRecord.AppState`, `GateRecord.Build`, `GateRecord.Guest`, `GateRecord.GuestExit`, `GateRecord.GuestExit.Reason`, `GateRecord.Kind`, `GateRecord.Outcome`, `GateRecord.PhaseTime`, `GateRecord.Verdict`, `GateRecord.Verdict.Result`, `GuestMemoryLog`, `GuestMemorySample`, `MemoryWindow`, `PhaseClock`.

**Old calculator’s speed and memory limits for its own tests.** `GateMeasurements`, `SwapClock`.

**Source file injected into the old calculator’s builds.** `HostSource`, `OuroborosHost`.

**Old calculator’s interrupted-request recovery.** `InterruptedPromptStore`, `InterruptedRequest`.

**Agent setup for editing the old calculator.** `OuroborosAgentSetup`.

**Prompt for editing the old calculator.** `OuroborosPrompt`, `OutsideAccess`.

**Swapped new builds of the old calculator in and out; in-app reload replaces it.** `SwapCover`, `SwapCover.Activity`, `SwapCover.Deadline`, `SwapCover.Effect`, `SwapCover.Event`, `SwapCover.Loss`, `SwapCover.Notice`, `SwapCover.Picture`, `SwapCover.Screen`, `SwapCover.Step`, `SwapCover.Target`, `SwapBootRecovery`, `SwapDependencies`, `SwapLaunchEvent`, `SwapLaunchTarget`, `SwapResult`, `SwapDriver`.

**Old calculator’s saved versions and data copies; on-device history now lives in OuroborosCore.** `ContainerCopy`, `ContainerCopyError`, `ReplacedData`, `ReplacedData.PutBack`, `Version`, `VersionDraft`, `VersionLocation`, `VersionPicture`, `VersionPlace`, `VersionRecord`, `VersionStoreError`, `VersionRules`, `VersionStore`, `VersionStoreIO`.

Reload types moved to that app's own module and are not in this list. Some public members went with these types.

## The guest file protocol

The host app and the code running inside a built app talk through files in one folder. The package has the host's end. **The other end is in each app.** The two agree only on the names and formats below: renaming one side still compiles, and screenshots, UI steps or notifications then fail while the app runs. Treat a change here as a change to every app's capture code. `Tests/AgentKitBuildTests/Frozen/FrozenGuestProtocolTests.swift` pins the host's side.

The folder is `Library/Logs/Appwright/<run ID>/` in the built app's data container (`GuestCaptureLocation` in AgentKit). The name is the same for every host.

Everything in it is written by code the host can't trust. The host reads only regular files, never follows a link, caps each size and refuses an answer that exists before its request. Write every file whole: under a temporary name, then renamed.

### Files the running app writes

| File | Written by | Holds |
|---|---|---|
| `output.log` | `osw_capture_install` | stdout and stderr, capped at 1 MB |
| `crash.txt` | `osw_capture_install`, `osw_capture_record_exception` | the crash record |
| `hangs.txt` | `osw_watch_start` | main-thread hangs, at most 16 KB |
| `memory.txt` | `osw_watch_start` | memory at the start and its peak |
| `oslog.txt` | the app's log hook, which asks `osw_log_entry_kept` what to copy | the built app's log entries, at most 64 KB, then `[oslog truncated at 64 KB]`. A first line `oslog unavailable: <reason>` says the log couldn't be read |

A stack overflow on a thread other than the one that called `osw_capture_install` ends the app but usually leaves no record in `crash.txt`, unless that thread set a signal stack of its own (`sigaltstack`).

`osw_log_entry_kept` takes the host's own log subsystems, including its runtime's, so their entries are left out.

### Screenshot (`OnDemandShot`)

1. The host creates an empty `req-<token>` and nudges the app (your `trigger`).
2. The app renames a finished `req-<token>.png` into place. The host waits 1.5 seconds and reads at most 25 MB.

### UI steps (`GuestStepDriver`)

1. The host writes `req-<token>.act`, a JSON array of steps, and nudges the app.
2. For step `i`, counted from 0, the app writes `req-<token>-<i>.json`, at most 32 KB. For a `shot` step it also writes `req-<token>-<i>.png`, or puts `"noShot": true` in the answer.

| Step | Keys beside `op` |
|---|---|
| `tap` | `id`, `label` |
| `scroll` | `dir` (`up` or `down`), and optionally `id`, `label` |
| `type` | `id`, `text`, `clear`, and optionally `label` |
| `back`, `shot` | none |
| `wait` | `ms` |

An answer is `{"status": "ok"}`, with `status` one of `ok`, `stale`, `notFound` or `noEffect`. It may add `"tree"`, the screen after the step in the format AgentKit's `ScreenTree` reads. `osw_resolve` finds the element for an `id` and `label`. Each step has 2.5 seconds, plus its own `ms` for a `wait`, and a call has 25 seconds in all.

### Notifications (`GuestNotifyChannel`)

1. The app writes `notify-<UUID>.json`, with the UUID in upper case, at most 16 KB (`osw_notify_write_request`).
2. The host writes `notify-<UUID>.reply`, at most 1 KB, and removes the request (`osw_notify_await_reply` reads and removes the reply).

A request has `"v": 1`, `"seq"` (1, 2, 3… in the order of the calls) and `"op"`:

| `op` | Also has |
|---|---|
| `authorize`, `settings`, `removeAll` | nothing |
| `remove` | `ids`, an array of strings |
| `add` | `id`, `title`, `subtitle`, `body`, `sound` (`"default"` or absent), `badge`, `trigger`, `unsupported` |

`trigger` is `{"interval": <seconds>}` or `{"calendar": {…}}`, each with an optional `"repeats"`. A calendar trigger has any of `year`, `month`, `day`, `weekday`, `hour`, `minute` and `second`. `unsupported` names what the hook found that can't be forwarded: `attachments`, `customSound`, `category`, `location` or `otherTrigger`.

An `id` is 1 to 128 bytes with no control characters. A title or subtitle is at most 256 characters and a body 2048. One project can have 20 pending notifications, and all projects 60.

A reply is `{"ok": true}`, or `{"ok": false, "error": "<text>"}`. For `authorize` and `settings` it adds `"status"`: `authorized`, `denied`, `notDetermined` or `provisional`.

### Other names both ends use

| Name | What it is |
|---|---|
| `OSW_TEST_EVENTS`, `OSW_TEST_FILTER` | Environment variables the launch sets for a tests build |
| `appwrightRunnerError` | The `kind` of the event a test runner writes when it fails itself |
| `__appwright_app_main` | The built app's own entry point, renamed in tests and preview builds |
| `deepLink`, `guestProject` | Keys in a scheduled notification's `userInfo`, which the host's notification delegate reads |
