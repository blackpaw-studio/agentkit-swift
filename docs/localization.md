# Localization

English is the source language. Each library target has its own `Resources/Localizable.xcstrings`; text is looked up
with `bundle: .module`. `scripts/l10n-sync.sh [--check]` keeps the catalogs in step with the source,
`scripts/l10n-lint.py` flags text that would not be localized.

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
| `ProjectStoreError`, `ProjectAssetError`, `ProjectAttachmentError` | `ProjectToolExecutor`'s catch |
| `BuildSettingError`, `BuildSettings.Key.title`, `valueDescription` | `set_build_setting` |
| `ProjectNotes.Error` | `update_notes` |
| `ToolInputError` (`AssetPath`, `AssetName`) | Tool validation; the Assets sheet reads the user text |
| `PackageManagerError`, `PackageSourceError`, `PackageResolverError`, `TargetRejection`, `PackageManifestError`, `PackagesResolvedError`, `PackageArchiveError` | `add_package`, `remove_package` |
| `PackageBuildPlanError`, `PackageBuildStepError`, `PackagePinsError` | The host's build result |
| `Checkpoint.title` | The "Restored checkpoint" note |

Why a package can't be used is built in both languages where the rejection is made. Reasons that travel as English
`String`s (manifest limitations, the resolver's own) are translated by `PackageReason`, so a new one needs a case
there; without it the user reads the English.

**Hosts:** anything a host sends to the model must use `message(for: .model)` (or `title(for: .model)`), not
`message`, `localizedDescription` or `errorDescription`.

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

## Persisted text

`thread.json` stores rendered text: outcome details (`.apiError`), `.pausedForNetwork(detail:)`, chat titles. Saved
chats keep the language they were written in. The stored format is unchanged.

The "Before restoring '…'" checkpoint label is the exception: it is stored in English (it also reaches the model) and
translated when shown.
