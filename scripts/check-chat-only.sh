#!/usr/bin/env bash
# Builds Samples/ChatOnly, which depends on AgentKit and AgentKitUI, and fails if a product of AgentKitBuild or
# AgentKitGuestCapture was built with them.
#
#   scripts/check-chat-only.sh [--no-build] [--scratch DIR]
#
# The scratch directory belongs to this check: a directory another build also uses would hold products the sample
# never asked for. The tests use --no-build and --scratch.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SAMPLE="$ROOT/Samples/ChatOnly"
scratch="$SAMPLE/.build"
build=1
while (($#)); do
  case "$1" in
    --no-build) build=0; shift ;;
    --scratch) scratch="$2"; shift 2 ;;
    *) echo "usage: scripts/check-chat-only.sh [--no-build] [--scratch DIR]" >&2; exit 2 ;;
  esac
done

if ((build)); then
  swift build --disable-keychain --package-path "$SAMPLE" --scratch-path "$scratch"
fi

fail=0
say() { echo "check-chat-only: $*" >&2; fail=1; }

# Finding the chat modules proves the search below looks at a real build.
for module in AgentKit AgentKitUI; do
  [[ -n "$(find "$scratch" -name "$module.swiftmodule")" ]] || say "no $module.swiftmodule under $scratch"
done

built="$(find "$scratch" \( -name '*AgentKitBuild*' -o -name '*AgentKitGuestCapture*' \) -prune)"
[[ -z "$built" ]] || say "the chat-only sample built these:"$'\n'"$built"

exit "$fail"
