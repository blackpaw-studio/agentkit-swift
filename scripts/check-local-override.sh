#!/usr/bin/env bash
# Fails when a local agentkit-swift override is staged or committed in an app repository. See docs/local-override.md.
#
#   scripts/check-local-override.sh [app repository]
set -euo pipefail
cd "$(git -C "${1:-.}" rev-parse --show-toplevel)"
fail=0
say() { echo "error: $*" >&2; fail=1; }

check() {  # check <label> <path> <git object prefix>
  local label=$1 path=$2 object=$3$2 body
  body=$(git show "$object" 2>/dev/null) || return 0
  case $path in
    *project.local.yml|*.local-packages/*) say "$label: $path is an override file" ;;
    *project.yml)
      awk '/^packages:/{p=1;next} p&&/^[^ #]/{p=0} p&&/^  [^ #]/{k=tolower($1)} p&&/^ +path:/&&k~/^agentkit/{bad=1} END{exit !bad}' <<<"$body" &&
        say "$label: $path points AgentKit at a local path" || true
      grep -qE '^[^#]*path:.*(agentkit-swift|\.local-packages)' <<<"$body" && say "$label: $path points at a local agentkit-swift" || true ;;
    *Package.swift)
      grep -qE '^[^/]*\.package\([^)]*path:[^)]*(agentkit|\.local-packages)' <<<"$body" && say "$label: $path uses a local agentkit-swift" || true ;;
    *Package.resolved)
      # A resolve with the override on drops the pin. It must stay wherever the manifest beside the lockfile names the
      # package (read from the tree, not history, so a shallow CI clone works).
      local dir=${path%Package.resolved} manifests
      manifests=$(git show "$3${dir}project.yml" 2>/dev/null || true; git show "$3${dir}Package.swift" 2>/dev/null || true)
      if grep -q 'agentkit-swift' <<<"$manifests" &&
         ! grep -q '"identity" *: *"agentkit-swift"' <<<"$body"; then
        say "$label: $path lost the agentkit-swift pin"
      fi ;;
  esac
}

pattern='(^|/)(project(\.local)?\.yml|Package\.swift|Package\.resolved)$|(^|/)\.local-packages/'
while IFS= read -r path; do check staged "$path" ':'; done < <(git ls-files | grep -E "$pattern" || true)
while IFS= read -r path; do check committed "$path" 'HEAD:'; done < <(git ls-tree -r --name-only HEAD | grep -E "$pattern" || true)
exit $fail
