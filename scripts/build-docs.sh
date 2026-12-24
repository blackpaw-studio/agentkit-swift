#!/usr/bin/env bash
# Builds the DocC documentation of AgentKit and AgentKitBuild as one static site for GitHub Pages.
#
#   scripts/build-docs.sh [output-dir]      (default: .build/docs-site)
#
# The site is built for the hosting base path /agentkit-swift/, so to look at it locally serve the *parent* of the
# output through that name:
#   mkdir -p /tmp/docs-preview && ln -sfn "$PWD/.build/docs-site" /tmp/docs-preview/agentkit-swift
#   python3 -m http.server --directory /tmp/docs-preview 8000
#   open http://localhost:8000/agentkit-swift/documentation/agentkit/
# AgentKitBuild is at documentation/agentkitbuild/ beside it.
#
# Any DocC diagnostic for either target (an unresolved link, a malformed directive) fails the build. The same script
# runs in CI (.github/workflows/docs.yml) so local and published output match.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/.build/docs-site}"
HOSTING_BASE_PATH="${HOSTING_BASE_PATH:-agentkit-swift}"
DERIVED="$ROOT/.build/docs-derived"
LOG="$ROOT/.build/docs-build.log"
TARGETS=(AgentKit AgentKitBuild)

cd "$ROOT"
mkdir -p "$ROOT/.build"
rm -rf "$DERIVED" "$OUT"

# xcodebuild docbuild (not swift-docc-plugin) so consumers of the package resolve no extra dependency.
# AgentKitBuild depends on AgentKit, so its scheme builds both archives.
echo "==> Building the DocC archives"
if ! xcodebuild docbuild \
        -scheme AgentKitBuild \
        -destination 'generic/platform=macOS' \
        -derivedDataPath "$DERIVED" \
        >"$LOG" 2>&1; then
    grep -E "warning:|error:|note:" "$LOG" | sort -u | head -60 || true
    echo "docbuild failed; full log: $LOG" >&2
    exit 1
fi

# DocC's own diagnostics for each target. Compiler warnings and the dependencies' docs aren't in these files.
# Found by name: the intermediate folder layout varies between Xcode versions.
archives=()
for target in "${TARGETS[@]}"; do
    diagnostics="$(find "$DERIVED/Build/Intermediates.noindex" -name "$target-diagnostics.json" -print -quit)"
    [ -n "$diagnostics" ] && [ -f "$diagnostics" ] || { echo "no $target DocC diagnostics file under $DERIVED" >&2; exit 1; }
    python3 -I - "$diagnostics" <<'PY'
import json, sys
found = json.load(open(sys.argv[1]))["diagnostics"]
for d in found:
    where = d.get("source", "").rsplit("/", 1)[-1]
    print(f'{d["severity"]}: {where}: {d["summary"]}', file=sys.stderr)
sys.exit(1 if found else 0)
PY
    archive="$DERIVED/Build/Products/Debug/$target.doccarchive"
    [ -d "$archive" ] || { echo "no archive at $archive" >&2; exit 1; }
    archives+=("$archive")
done

ARCHIVE="$DERIVED/AgentKit-merged.doccarchive"
"$(xcrun --find docc)" merge "${archives[@]}" --synthesized-landing-page-name AgentKit --output-path "$ARCHIVE"

echo "==> Transforming for static hosting at /$HOSTING_BASE_PATH/"
"$(xcrun --find docc)" process-archive transform-for-static-hosting "$ARCHIVE" \
    --output-path "$OUT" \
    --hosting-base-path "$HOSTING_BASE_PATH"

# The bare Pages URL has no page of its own: send it to the module's landing page. Relative, so it works under any base path.
cat >"$OUT/index.html" <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>AgentKit</title>
<meta http-equiv="refresh" content="0; url=documentation/agentkit/">
<link rel="canonical" href="documentation/agentkit/">
</head>
<body><a href="documentation/agentkit/">AgentKit documentation</a></body>
</html>
HTML

echo "==> Done: $OUT"
