#!/usr/bin/env bash
# Layering check: who may depend on whom.
#
#   scripts/check-layering.sh [--root DIR] [--manifest FILE]
#
# - AgentActivityModel, AgentKit and AgentKitUI never depend on or import AgentKitBuild or AgentKitGuestCapture.
# - AgentActivityModel and AgentKit never depend on or import AgentKitUI, which sits on top of them.
# - AgentKitBuild never depends on or imports AgentKitUI or AgentKitGuestCapture.
# - AgentKitBuild has no names of its own: they come from the app, as a BuildHost without a default.
#
# A dependency counts however many targets it passes through. Also asserts that all five targets exist, and that
# Package.swift declares the AgentKitUI, AgentKitBuild and AgentKitGuestCapture libraries.
# (A `grep SwiftUI` check would be wrong: AgentKit's project templates contain `import SwiftUI` inside string literals.)
#
# --root checks another directory, and --manifest reads `swift package dump-package` output from a file. The tests
# use both.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
manifest_file=""
while (($#)); do
  case "$1" in
    --root) ROOT="$2"; shift 2 ;;
    --manifest) manifest_file="$2"; shift 2 ;;
    *) echo "usage: scripts/check-layering.sh [--root DIR] [--manifest FILE]" >&2; exit 2 ;;
  esac
done
if [[ -n "$manifest_file" ]]; then
  manifest="$(cat "$manifest_file")"
  cd "$ROOT"
else
  cd "$ROOT"
  manifest="$(swift package --disable-keychain dump-package)"
fi

fail=0
say() { echo "check-layering: $*" >&2; fail=1; }

# Every target `$1` depends on, directly or through other targets, one per line.
dependencies_of() {
  jq -r --arg from "$1" '
    (.targets | map({key: .name, value: [.dependencies[] | (.byName // .target // .product)[0]]}) | from_entries) as $of
    | def reach($seen; $queue):
        if $queue == [] then $seen
        else ([$of[$queue[0]][]?] - $seen) as $new | reach($seen + $new; $queue[1:] + $new)
        end;
      reach([]; [$from])[]
  ' <<<"$manifest"
}

# A target's source directory: its `path` if the manifest sets one.
sources_of() {
  jq -r --arg t "$1" '([.targets[] | select(.name == $t) | .path // empty][0]) // "Sources/\($t)"' <<<"$manifest"
}

# Any access level or attribute, on the same line as `import` or not, and `import struct Module.Name`.
MODIFIER='(@[A-Za-z_]+(\([^)]*\))?|public|package|internal|fileprivate|private|open)'
KIND='(typealias|struct|class|enum|protocol|let|var|func|actor|macro)'
imports_of() {
  echo "(^|;|\*/)[[:space:]]*(${MODIFIER}[[:space:]]+)*import[[:space:]]+(${KIND}[[:space:]]+)?$1([^A-Za-z0-9_]|\$)"
}

# forbid TARGET MODULE...
forbid() {
  local target="$1" module dependencies sources
  shift
  dependencies="$(dependencies_of "$target")"
  sources="$(sources_of "$target")"
  for module in "$@"; do
    if grep -qxF "$module" <<<"$dependencies"; then
      say "target $target depends on $module"
    fi
    if [[ -d "$sources" ]] && grep -rnE --include='*.swift' "$(imports_of "$module")" "$sources"; then
      say "$target sources import $module"
    fi
  done
}

for product in AgentKitUI AgentKitBuild AgentKitGuestCapture; do
  jq -e --arg p "$product" 'any(.products[]; .name == $p and (.type | has("library")))' <<<"$manifest" >/dev/null \
    || say "Package.swift has no $product library product"
done

# A renamed target would otherwise pass every rule written for its old name.
for target in AgentActivityModel AgentKit AgentKitUI AgentKitBuild AgentKitGuestCapture; do
  jq -e --arg t "$target" 'any(.targets[]; .name == $t)' <<<"$manifest" >/dev/null \
    || say "Package.swift has no target $target"
done

forbid AgentActivityModel AgentKitUI AgentKitBuild AgentKitGuestCapture
forbid AgentKit AgentKitUI AgentKitBuild AgentKitGuestCapture
forbid AgentKitUI AgentKitBuild AgentKitGuestCapture
forbid AgentKitBuild AgentKitUI AgentKitGuestCapture

# AgentIdentity's defaults are one app's names, so an identity made here could give another app that app's links and
# Keychain items. Only BuildHost makes one, from names the app has to give.
build_sources="$(sources_of AgentKitBuild)"
if [[ -d "$build_sources" ]]; then
  names='AgentIdentity(\.init)?\(|:[[:space:]]*BuildHost\??[[:space:]]*=[^=]|subsystem:'
  if grep -rnE --include='*.swift' --exclude=BuildHost.swift "^([^/]|/[^/])*(${names})" "$build_sources"; then
    say "AgentKitBuild sources have names of its own; take a BuildHost, without a default, and use its names"
  fi
fi

exit "$fail"
