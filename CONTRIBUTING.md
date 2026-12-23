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
```

`swift test` builds for macOS only; the last command compiles the iOS-only code.

## Layering

`AgentKitUI` sits on top of `AgentKit`. `AgentKit` and `AgentActivityModel` never depend on or import `AgentKitUI`.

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
