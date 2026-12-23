#!/usr/bin/env bash
# Keeps the string catalogs in step with the source.
#
#   scripts/l10n-sync.sh          build, then add new keys to the catalogs and mark unused ones stale
#   scripts/l10n-sync.sh --check  change nothing; fail if a catalog is out of date or holds a stale key
#
# The keys come from the compiler's .stringsdata files. Both macOS and the iOS simulator are built, so strings inside
# `#if os(iOS)` and `#elseif canImport(AppKit)` are both seen. These are Xcode builds: on a shared host run this under
# its heavy-job queue. Build output stays in .build/l10n for the next run.
# They build the tests too: that is the only way to reach AgentKitBuild, which no product has yet.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT"
TARGETS=(AgentKit AgentKitBuild AgentKitUI AgentActivityModel)
DERIVED="$ROOT/.build/l10n"

check=0
case "${1:-}" in
  "") ;;
  --check) check=1 ;;
  *) echo "usage: scripts/l10n-sync.sh [--check]" >&2; exit 2 ;;
esac

WORK="$(mktemp -d "${TMPDIR:-/tmp}/l10n-sync.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

for platform in "macOS" "iOS Simulator"; do
  echo "l10n-sync: building for $platform" >&2
  xcodebuild build-for-testing -quiet -scheme AgentKit-Package -destination "generic/platform=$platform" \
    -derivedDataPath "$DERIVED" ARCHS=arm64 SWIFT_EMIT_LOC_STRINGS=YES >"$WORK/build.log" 2>&1 \
    || { cat "$WORK/build.log" >&2; exit 1; }
done

# The .stringsdata files of one target whose source file still exists (incremental builds keep those of deleted files).
stringsdata() {
  python3 -I - "$DERIVED/Build/Intermediates.noindex" "$ROOT/Sources/$1" "$1-t.build" <<'PY'
import json, pathlib, sys
intermediates, sources, target = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
for data in sorted(intermediates.glob(f"*.build/*/{target}/Objects-normal/*/*.stringsdata")):
    source = pathlib.Path(json.loads(data.read_text()).get("source", ""))
    if source.is_relative_to(sources) and source.is_file():
        print(data)
PY
}

fail=0
for target in "${TARGETS[@]}"; do
  catalog="Sources/$target/Resources/Localizable.xcstrings"
  stringsdata "$target" >"$WORK/$target.list"
  # Syncing against nothing would mark every key stale, so a missing build output is an error.
  [[ -s "$WORK/$target.list" ]] || { echo "l10n-sync: no .stringsdata for $target under $DERIVED" >&2; exit 1; }
  args=()
  while IFS= read -r file; do args+=(--stringsdata "$file"); done <"$WORK/$target.list"

  synced="$catalog"
  if ((check)); then
    # The copy keeps the file name: sync reads the table name from it.
    mkdir -p "$WORK/$target"
    synced="$WORK/$target/Localizable.xcstrings"
    cp "$catalog" "$synced"
  fi
  xcrun xcstringstool sync "$synced" "${args[@]}"

  if ((check)) && ! diff -u --label "$catalog" --label "$catalog (synced)" "$catalog" "$synced"; then
    echo "l10n-sync: $catalog is out of date; run scripts/l10n-sync.sh" >&2
    fail=1
  fi
  if grep -q '"extractionState" *: *"stale"' "$synced"; then
    echo "l10n-sync: $catalog has stale keys (no longer in the source); remove them" >&2
    ((check)) && fail=1
  fi
done
exit "$fail"
