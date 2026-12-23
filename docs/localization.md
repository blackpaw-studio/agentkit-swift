# Localization

English is the source language and the only one shipped. Each library target has its own
`Resources/Localizable.xcstrings`; text is looked up with `bundle: .module`.

## Host rule

**Send a model only English: `message(for: .model)` for an error, `title(for: .model)` for a title.** `message`,
`title`, `localizedDescription` and `errorDescription` are the user's text, in their language.

`message(for: .model)` works on any error. Foundation translates a system error's `localizedDescription` once the app
ships another language, so `EnglishErrorText` words URL, file and POSIX errors again from their domain and code; a code
it doesn't know reads "<domain> error <code>". Use it, never `localizedDescription`, for anything a model or a log
reads. A `LocalizedError` that isn't `AudienceDescribing` is taken at its word: a host whose errors are translated
should conform them.

## Adding text

- Build it where it is shown, as a whole sentence: `String(localized: "…", bundle: .module)`, or `Text("…", bundle:
  .module)` in a view.
- Counted sentences take plural variations in the catalog (`one`, `other`), one key per noun. `scripts/l10n-sync.sh`
  adds the key; the variations are written by hand. A zero case with its own wording stays a branch in code.
- Numbers that aren't counts (status codes, ports, line numbers, sizes) go in as `String(n)`, so they aren't grouped.
  A count that can reach 1,000 and was printed ungrouped takes a `String` from 1,000 up.
- User and model data is shown with `Text(verbatim:)`. A `String` already localized where it was built keeps `Text(x)`
  with a `// l10n: <source>` comment.
- Public API stays `String`.

`scripts/l10n-sync.sh [--check]` keeps the catalogs in step with the source, `scripts/l10n-lint.py` flags text that
would not be localized. Neither sees a `String` built in code and passed on, so check those by reading.

An incremental `swift test` can keep an old copy of a resource bundle inside a test bundle, which shows up as plural
tests failing at 1. `swift package clean` clears it.

## Who reads the text

| Reader | Rule |
|---|---|
| User only | `String(localized:bundle: .module)` where the text is built |
| User and model | `TextAudience`: the model always gets English, the user their language |
| Model, log or compiler output | Stays English |

## AgentKit and AgentActivityModel

### User only (localized)

| Source | Text |
|---|---|
| `AgentRunPresentation.swift` | Run header status, outcome cards (with `AgentRunner.contextFullMessage`) |
| `AgentLogPresentation`, `AgentStepFeed` | Run log rows and sub-lines. Only AgentKitUI, the eval view and a demo read them |
| `AgentChatPresentation.swift` | Header subtitle, request digest, "Didn't Finish" |
| `AgentAccessoryStatus`, `AgentActivityMapping`, `AgentNotificationPolicy` | Accessory, Live Activity line, notifications |
| `AgentActivityState.Phase.label` | Live Activity and widget |
| `ChatCostTotal.spokenCost`, `AgentCheckTracker`, `AgentBackgroundNote` | Spoken cost, check banner and toast, background note |
| `AgentQuestionPresentation` | "You decide", "Not answered" |
| `ToolInputPreview`, `LiveWriteChange`, `AgentFormat.bytes`/`duration` | Live card and figures |
| `RowStatus`, `KeyScreenRules`, `KeyScreenBacking`, `AgentKeys`, `KeyScreenSpec` | Settings rows and key screens |
| `EndpointURLValidator`, `CustomEndpointDraft`, `ModelListClient`, `ModelProvider.custom` | Provider settings |
| `AgentError`, `AgentThreadError`, `AgentChatError`, `AgentChatArchiveError`, `AgentSnapshotError`, `AgentReviewError` | Errors shown in the chat |
| `AttachmentReject`, `AssetImportError`, `AttachmentDraft.noticeText` | Attachment chips and the Assets sheet |
| `AssetOrganizer`, `ProjectAssetError.moveRejected` | Assets sheet folder actions |
| `ChatTitle.untitled`, `ProjectTemplate.name`/`summary`, `ProjectSettingsSummary` | Lists and pickers |
| `PackagesModel`, `PreviewSnapshotError`, `GuestCrashPresentation.noOutput` | Packages sheet, preview, crash screen |

### User and model (audience split)

Each conforms to `AudienceDescribing` (or offers a `for:` variant). `errorDescription`, `message`, `title` give the
user's text; model call sites use `message(for: .model)` and friends.

| Source | Reaches the model through |
|---|---|
| `ProjectStoreError`, `ProjectAssetError`, `ProjectAttachmentError`, `RootFileError` | `ProjectToolExecutor`'s catch |
| `BuildSettingError`, `BuildSettings.Key.title`, `valueDescription` | `set_build_setting` |
| `ProjectNotes.Error` | `update_notes` |
| `ToolInputError` (`AssetPath`, `AssetName`) | Tool validation; the Assets sheet reads the user text |
| `PackageManagerError`, `PackageSourceError`, `PackageResolverError`, `TargetRejection`, `PackageManifestError`, `PackagesResolvedError`, `PackageArchiveError` | `add_package`, `remove_package` |
| `PackageBuildPlanError`, `PackageBuildStepError`, `PackagePinsError` | The host's build result |
| `Checkpoint.title` | The "Restored checkpoint" note |

Why a package can't be used is built in both languages where the rejection is made. Reasons that travel as English
`String`s (manifest limitations, the resolver's own) are translated by `PackageReason`, so a new one needs a case
there; without it the user reads the English.

### English on purpose

- Prompts, tool schemas and tool results (`AgentPrompt`, `AgentTools`, `AgentRunner` notices, `BuildFeedback`,
  history compactors, `AppleDocsLookup`, web tools, `AssetDownloadError`, `AgentBuildMapping`, run/test reports,
  `NetworkAccess` options and results, `AgentReviewPresentation`'s "Fix these" prompt).
- Logs and on-disk records: `AgentFormat.count`/`usage` (`AgentLogFormat.swift`), `AgentRunFiles`, `agent.json`,
  `BackgroundDiagnostics`, `PageSlice.label`, crash `reasonLine` and `copyText`.
- Compiler-style output: package and preview diagnostics.
- Technical detail shown inside a localized sentence or card: parser and archive reasons, the runner's
  `.apiError` codes ("invalid thread", "output cut off"), API error bodies, `AgentThreadError.diagnosticDetail`.
- Developer screens: `EvalRecord`, `EvalLaunch`, `EvalRunner`, `ModelPickerModel.unpricedReason` (eval only), E2E and probe
  verdicts.
- Names and data: brands, model names, units (`AssetSize`, "k"/"M" tokens), default project and file names,
  generated templates.

## AgentKitUI

Everything the views word themselves is in the `AgentKitUI` catalog. Text they get from AgentKit (log rows, outcomes,
header, attachment rejections) arrives already localized. Shown as given: what the host supplies (`AgentChatHost`
notes and result lines, `AgentMetric` values), model and user text, file sizes (`AssetSize`), and the eval-only "no
prices" reason in the model picker.

## Persisted text

`thread.json` stores rendered text: outcome details (`.apiError`) and chat titles. Saved chats keep the language they
were written in. The stored format is unchanged.

The run files (`agent.json`, `progress.jsonl`) are English. An outcome holds the user's text, so the runner keeps the
English of an error it quoted and `makeRecord` writes that; a network pause is logged in English to begin with.

The "Before restoring '…'" checkpoint label is stored in English too (it also reaches the model) and translated when
shown.
