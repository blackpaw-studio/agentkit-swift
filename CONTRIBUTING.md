# Contributing

Bug reports and questions go in [GitHub issues](https://github.com/blackpaw-studio/agentkit-swift/issues).

## Requirements

- macOS with Xcode 27 or later (Swift 6.4 tools) and an iOS Simulator platform
- Python 3 and [`jq`](https://jqlang.org), used by the check scripts

## Checks

Every pull request has to pass these. Run them from the repository root:

```sh
scripts/check-layering.sh
scripts/check-guest-capture-ios.sh
python3 -I scripts/l10n-lint.py
python3 -I -m unittest discover -s scripts/tests
swift test
scripts/l10n-sync.sh --check
xcodebuild build-for-testing -quiet -scheme AgentKit-Package \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/l10n ARCHS=arm64 SWIFT_EMIT_LOC_STRINGS=YES
swift build --package-path Samples/BuildApp
scripts/check-chat-only.sh
```

`swift test` builds for macOS only; the `xcodebuild` command compiles the iOS-only code.

## Layering

`AgentKitUI` sits on top of `AgentKit`. `AgentKit` and `AgentActivityModel` never depend on or import `AgentKitUI`.

`AgentKitBuild`, which builds and runs apps, and `AgentKitGuestCapture`, C code that runs inside a built app, are
opt-in products. An app that only chats gets neither:

- `AgentActivityModel`, `AgentKit` and `AgentKitUI` never depend on or import `AgentKitBuild` or `AgentKitGuestCapture`.
- `AgentKitBuild` never depends on or imports `AgentKitUI` or `AgentKitGuestCapture`.
- `AgentKitBuild` has no app's names in its links, logs, background tasks or text. They come from the app, as a
  `BuildHost` that is never given a default.

`scripts/check-layering.sh` checks these rules, counting indirect dependencies. `scripts/check-chat-only.sh` builds
[Samples/ChatOnly](Samples/ChatOnly), which depends on `AgentKit` and `AgentKitUI`, and fails if either of the two was
built with it. [Samples/BuildApp](Samples/BuildApp) depends on both products and holds the code of AgentKitBuild's
getting-started article; a script test fails if the article and the sample differ.

### Parity with the apps

`AgentKitBuild` was moved here from [Appwright](https://github.com/blackpaw-studio/appwright) and
[Ouroboros](https://github.com/blackpaw-studio/ouroboros). Until both use it, this lists what the package still lacks
from a local clone of either, without changing the clone:

```sh
python3 -I scripts/build-parity.py <appwright-clone> --ref origin/main
python3 -I scripts/build-parity.py <ouroboros-clone> --source ouroboros --ref <commit>
```

`--help` describes the reports, the map in `docs/agentkitbuild-moved-files.tsv` and what the script can't see. It is
temporary, and no pull request has to pass it.

## Errors that name the app

The app's name comes from `BuildHost`. Where it goes depends on how the error's text is read:

- An error read through `localizedDescription` or `message(for:)` carries `appName` in the case that needs it, set by
  the code that throws it.
- Everything else takes `host:` when it is turned into text.

`host:` goes after the required parameters and before the ones with defaults.

## Text and translations

Text a user reads is localizable. Text sent to a model stays English. The rules are in
[docs/localization.md](docs/localization.md). When you add or remove localized text, run `scripts/l10n-sync.sh` to
update the String Catalogs, and delete any keys it reports as stale.

## Tests

A change in behavior comes with tests for it. A bug fix comes with a test that fails without the fix.

Goldens under `Tests/AgentKitTests/Fixtures` pin the tool list, the encoded requests and the prompt. Re-record one only
for a deliberate change, with `GOLDEN_RECORD=1 swift test --filter <suite>`.

## Pull requests

- Keep each pull request to one change, and say what it does and why.
- Use [Conventional Commits](https://www.conventionalcommits.org) messages, such as `fix: …` or `feat: …`.
- Make sure the checks above pass.

## License

Contributions are accepted under the [Apache License 2.0](LICENSE), the license of this project.
