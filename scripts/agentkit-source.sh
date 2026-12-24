#!/bin/sh
# Prints which copy of agentkit-swift an Xcode build uses: a local checkout or the pinned version.
# For an app's build phase, so copy this file into the app. It reads Xcode's SRCROOT and PROJECT_FILE_PATH.
# See docs/local-override.md.
set -eu
project=$PROJECT_FILE_PATH/project.pbxproj
resolved=$PROJECT_FILE_PATH/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

local_path=$(sed -nE 's/.*relativePath = "?([^";]*(agentkit-swift|\.local-packages)[^";]*)"?;.*/\1/p' "$project" | head -n 1)
if [ -n "$local_path" ]; then
  case $local_path in /*) ;; *) local_path=$SRCROOT/$local_path ;; esac
  checkout=$(cd "$local_path" && pwd -P)
  revision=$(git -C "$checkout" describe --always --dirty 2>/dev/null || echo "an unknown commit")
  echo "warning: AgentKit: local checkout $checkout at $revision"
  exit 0
fi

pinned=
if [ -f "$resolved" ]; then
  # The version of the agentkit-swift pin, or its commit when it has no version.
  pinned=$(awk -F'"' '/"identity" *:/{inside=($4=="agentkit-swift")}
    inside && $2=="revision"{revision=$4} inside && $2=="version" && $4!=""{version=$4}
    END{print (version != "" ? version : revision)}' "$resolved")
fi
if [ -n "$pinned" ]; then
  echo "note: AgentKit: pinned $pinned"
else
  echo "warning: AgentKit: can't tell which copy this build uses: no pin in $resolved"
fi
