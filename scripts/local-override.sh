#!/usr/bin/env bash
# Points an app's XcodeGen project at this agentkit-swift checkout, or back at the version the app pins.
#
#   <agentkit-swift checkout>/scripts/local-override.sh on  <app directory holding project.yml>
#   <agentkit-swift checkout>/scripts/local-override.sh off <app directory holding project.yml>
#
# Nothing the app tracks changes: it must gitignore `project.local.yml` and `.local-packages/`. A plain
# `xcodegen generate`, or a script that runs it, goes back to the pin: run `on` again. See docs/local-override.md.
set -euo pipefail
usage="usage: scripts/local-override.sh on|off <app directory>"
MODE=${1:?$usage}
APP=$(cd "${2:?$usage}" && pwd)
AGENTKIT=$(cd "$(dirname "$0")/.." && pwd -P)
SPEC=$APP/project.local.yml
LINKS=$APP/.local-packages
LINK=$LINKS/agentkit-swift
MARKER="# Written by agentkit-swift's scripts/local-override.sh."
die() { echo "error: $*" >&2; exit 1; }

[ -f "$APP/project.yml" ] || die "no project.yml in $APP"
if [ -e "$SPEC" ] && ! grep -qxF "$MARKER" "$SPEC"; then
  die "$SPEC wasn't written by this script, so it is left alone"
fi
if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
  die "$LINK isn't a link, so it is left alone"
fi

case $MODE in
  on)
    for path in "$SPEC" "$LINK"; do
      git -C "$APP" check-ignore -q "$path" || die "$path is not gitignored in the app"
    done
    # The key the app already gives the package, so its `package:` references still resolve.
    KEY=$(awk '/^packages:/{p=1;next} p&&/^[^ #]/{p=0} p&&/^  [^ #]/{k=$1;sub(/:$/,"",k)} p&&/url:.*agentkit-swift/{print k;exit}' "$APP/project.yml")
    # A local package takes its identity from its folder's name, so it is linked under the repository's name: a
    # checkout in a folder called anything else would not override the URL dependency.
    mkdir -p "$LINKS"
    ln -sfn "$AGENTKIT" "$LINK"
    printf '%s\ninclude:\n  - project.yml\npackages:\n  %s:REPLACE:\n    path: .local-packages/agentkit-swift\n' \
      "$MARKER" "${KEY:-AgentKit}" >"$SPEC"
    (cd "$APP" && xcodegen generate --spec project.local.yml)
    echo "agentkit-swift -> $AGENTKIT"
    ;;
  off)
    rm -f "$SPEC" "$LINK"
    rmdir "$LINKS" 2>/dev/null || true
    (cd "$APP" && xcodegen generate)
    echo "agentkit-swift -> the pinned version"
    ;;
  *) die "$usage" ;;
esac
