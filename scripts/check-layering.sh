#!/usr/bin/env bash
# Layering check: AgentKitUI sits on top of AgentKit, never the other way around.
#
#   scripts/check-layering.sh
#
# Asserts that Package.swift declares an AgentKitUI library, that the lower targets don't depend on it, and that no
# source under them imports it. (A `grep SwiftUI` check would be wrong: AgentKit's project templates contain
# `import SwiftUI` inside string literals.)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
fail=0
say() { echo "check-layering: $*" >&2; fail=1; }

manifest="$(swift package dump-package)"

jq -e '.products[] | select(.name == "AgentKitUI" and (.type | has("library")))' <<<"$manifest" >/dev/null \
  || say "Package.swift has no AgentKitUI library product"

for target in AgentKit AgentActivityModel; do
  if jq -e --arg t "$target" '
      .targets[] | select(.name == $t) | [.dependencies[] | (.byName // .target // .product)[0]] | index("AgentKitUI")
    ' <<<"$manifest" >/dev/null; then
    say "target $target depends on AgentKitUI"
  fi
done

if grep -rnE '^\s*(@_exported\s+)?import\s+AgentKitUI' Sources/AgentKit Sources/AgentActivityModel; then
  say "AgentKit sources import AgentKitUI"
fi

exit "$fail"
