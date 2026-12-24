# Working on an app and this package together

An app normally pins a version of this package. To change both at once, point the app at a local checkout for a while. The pin in the app's tracked files stays as it is.

The risk is forgetting which copy a build used: regenerating the project silently goes back to the pin. So have the build say it.

## Show the source in every build

Copy [`scripts/agentkit-source.sh`](../scripts/agentkit-source.sh) into your app's repository and run it as a build phase. In an XcodeGen `project.yml`:

```yaml
targets:
  MyApp:
    preBuildScripts:
      - name: Show the AgentKit source
        path: scripts/agentkit-source.sh
        basedOnDependencyAnalysis: false
```

Each build then logs one of these:

```
note: AgentKit: pinned 0.5.0
warning: AgentKit: local checkout /path/to/agentkit-swift at 0.5.0-3-gabc1234-dirty
```

The warning also shows in Xcode's issue navigator. `xcodebuild -quiet` hides the script's output.

The script reads the generated project and its `Package.resolved`. It needs user script sandboxing (`ENABLE_USER_SCRIPT_SANDBOXING`) to be off for that target, and it looks for `Package.resolved` inside the `.xcodeproj`, not inside a separate `.xcworkspace`.

## XcodeGen projects

Add these to the app's `.gitignore`:

```
project.local.yml
.local-packages/
```

Then, from your agentkit-swift checkout:

```sh
scripts/local-override.sh on  <app directory holding project.yml>
scripts/local-override.sh off <app directory holding project.yml>
```

`on` links the checkout as `.local-packages/agentkit-swift`, writes a `project.local.yml` that replaces the package with that path, and generates the project from it. The link matters: Swift takes a local package's identity from its folder name, so a checkout in a folder with another name would not replace the dependency.

`off` removes both and generates the project from `project.yml`. The script leaves a `project.local.yml` that it did not write alone, and stops.

A plain `xcodegen generate`, or any script that runs it, goes back to the pin. Run `on` again afterwards.

## SwiftPM packages

For a package without an Xcode project:

```sh
swift package edit agentkit-swift --path ../agentkit-swift
swift package unedit agentkit-swift
```

While the package is edited, `swift package show-dependencies` lists it as `@unspecified` instead of a version, and `Package.resolved` has no pin for it. `unedit` puts the pin back. Don't commit in between.

## Keep it out of commits

```sh
scripts/check-local-override.sh <app repository>
```

It fails if an override file is staged or committed, if a manifest points at a local copy, or if a `Package.resolved` lost the pin. Run it in your app's CI or a pre-commit hook.
