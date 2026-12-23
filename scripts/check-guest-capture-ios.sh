#!/usr/bin/env bash
# Compiles AgentKitGuestCapture for iOS as app-extension code, with any warning an error.
#
#   scripts/check-guest-capture-ios.sh
#
# A host links this target into an app extension. SwiftPM doesn't pass -fapplication-extension, so without this check a
# call to an API that extensions can't use would go unnoticed until an app's build or review.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCES="$ROOT/Sources/AgentKitGuestCapture"
checked=0
fail=0

while IFS= read -r -d '' file; do
  checked=$((checked + 1))
  xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -fapplication-extension -Werror \
    -I "$SOURCES/include" -c "$file" -o /dev/null || fail=1
done < <(find "$SOURCES" \( -name '*.c' -o -name '*.m' \) -print0)

if [ "$checked" -eq 0 ]; then
  echo "check-guest-capture-ios: no sources under $SOURCES" >&2
  exit 1
fi
exit "$fail"
