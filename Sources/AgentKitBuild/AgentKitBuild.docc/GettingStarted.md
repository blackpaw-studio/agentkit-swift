# Getting started

Give the app its names, get an iOS SDK, compile a project and show what went wrong.

## Overview

The code here is part of [Samples/BuildApp](https://github.com/blackpaw-studio/agentkit-swift/tree/main/Samples/BuildApp), which CI builds. It leaves out what your app supplies: the compiler, the runtime that loads a built app, and the views.

Add the `AgentKit` and `AgentKitBuild` products to your app, and `AgentKitGuestCapture` to the process that runs built apps. The package's README shows how.

## Name your app

Everything that goes into a link, a background task, a log, a saved key or a sentence the user reads comes from one ``BuildHost``. Every name has to be given; a name that can't be used throws ``BuildHost/InvalidName``.

```swift
/// The app's names. Make one at launch and pass it to everything that asks for a `host:`.
public func makeBuildHost() throws -> BuildHost {
    try BuildHost(
        appName: "Workbench",
        linkScheme: "workbench",  // declared in the app's Info.plist
        linkHost: "agent",
        backgroundTaskFallbackPrefix: "com.example.workbench.agent.",
        logSubsystem: "com.example.workbench",
        webUserAgent: "Workbench/1",
        keychainServicePrefix: "com.example.workbench")  // never change this after a release
}

/// The Keychain service your own `SecItem` code saves the Anthropic key under.
public func anthropicKeyService(host: BuildHost) -> String {
    host.agentIdentity.keychainService("anthropic")
}
```

Choose `keychainServicePrefix` once. The names your saved API keys and tokens go by are made from it, as `<prefix>.<name>`. If a later version of your app changes it, the app looks under new names: what the user saved is still in the Keychain, but the app no longer finds it. Nothing moves it for you.

Changing `linkScheme` also breaks links that were handed out under the old one, such as those in delivered notifications.

Your `Info.plist` declares the link scheme. To ask SideStore or AltStore for a signing certificate, list `sidestore`, `altstore-classic` and `altstore` in `LSApplicationQueriesSchemes`.

For AgentKit's background tasks, add `<bundle ID>.agent.*` to `BGTaskSchedulerPermittedIdentifiers`.

A few stored names are the same in every app, inside its own container, and some contain `appwright`, such as `Library/Logs/Appwright`. Leave them as they are.

## Give AgentKit the same names

AgentKit's `identity:` parameters have defaults that are another app's names, so pass yours. Set your own `AgentPromptConfig` too.

```swift
/// AgentKit takes the same names as `identity:`. Leaving it out gives the chat another app's names.
@MainActor
public func makeChat(store: ProjectStore, projectID: UUID, builder: any AgentBuilding, host: BuildHost,
                     prompt: AgentPromptConfig,
                     backend: @escaping @MainActor (AgentModel) -> any AgentBackend) -> AgentChat {
    AgentChat(store: store, projectID: projectID, builder: builder, isKnownSymbol: { _ in true },
              backend: backend, identity: host.agentIdentity, prompt: prompt)
}
```

## Get an iOS SDK

Compiling needs an iOS SDK. The package's catalog lists the versions it can read, and ``SDKLibrary`` keeps one ``SDKSetupModel`` per version for your settings screen.

An *index* says where each SDK file sits inside one Xcode download. The device fetches only those parts from Apple. The package ships the indexes for the versions in ``SDKCatalog/Catalog/bundled``, and ``SDKCatalog/bundledIndexURL(for:)`` finds one. To add a version of your own, make an ``SDKCatalog/Pin`` with the SHA-256 of your index file, put it in your own ``SDKCatalog/Catalog``, and ship the file. An index whose hash differs from its pin is refused.

```swift
/// Where one SDK's index comes from: the package's own file, or one your app ships for a pin of your own.
public func indexLoader(for pin: SDKCatalog.Pin, appResources: URL) -> SDKIndexLoader {
    let file = SDKCatalog.bundledIndexURL(for: pin)
        ?? appResources.appendingPathComponent("\(pin.resourceName).json")
    return SDKIndexLoader(bundled: FileIndexSource(url: file), remote: nil, pin: pin)
}

/// The download and installed sizes the setup screen shows, with Swift Testing's added to the SDK's.
public func sdkSizes(for pin: SDKCatalog.Pin, appResources: URL) async -> SDKSetupModel.Sizes? {
    guard let index = try? await indexLoader(for: pin, appResources: appResources).load() else { return nil }
    var testing: SDKIndex?
    if let testingPin = SDKCatalog.testing(for: pin) {
        testing = try? await indexLoader(for: testingPin, appResources: appResources).load()
    }
    let testingDownload = testing?.totals.downloadBytes ?? 0
    return SDKSetupModel.Sizes(download: index.totals.downloadBytes + testingDownload,
                               installed: index.totals.installedBytes + (testing?.totals.installedBytes ?? 0),
                               xipURL: index.xip.url, testingDownload: testingDownload)
}

/// Every SDK version in the package's catalog, for your settings screen. `gate` is your app's build lock, so an SDK
/// is never deleted while a build reads it.
@MainActor
public func makeSDKLibrary(host: BuildHost, appResources: URL, gate: ToolchainGate) -> SDKLibrary {
    let catalog = SDKCatalog.Catalog.bundled
    let sdkRoot = SDKLocator.defaultRoot()
    return SDKLibrary(
        catalog: catalog,
        locator: SDKLocator(sdkRoot: sdkRoot, bundleResources: appResources, catalog: catalog),
        buildPlatform: .device,
        defaults: SDKDefaults(storage: .standard, catalog: catalog),
        host: host,
        makeInstaller: { pin, session in
            SDKInstaller.live(
                loader: indexLoader(for: pin, appResources: appResources),
                testingLoader: SDKCatalog.testing(for: pin).map { indexLoader(for: $0, appResources: appResources) },
                session: session, sdkRoot: sdkRoot, toolchain: gate)
        },
        loadSizes: { await sdkSizes(for: $0, appResources: appResources) },
        testingPin: SDKCatalog.testing)
}
```

Downloading needs the user's Apple session. When ``SDKLibrary/isSigningIn`` turns true, show a web view of the version's ``SDKSetupModel/Sizes/signInURL``. After the user signs in, make an ``AppleDownloadCookie`` from the `ADCDownloadAuth` cookie of an Apple domain and pass it to ``SDKLibrary/signedIn(_:)``. The session is kept in memory only.

## Compile and link

``ToolchainLayout`` finds the parts in your app's folders: a `ResourceDir` folder with the compiler's resource directory and `libclang_rt.ios.a.lzfse`, and your frameworks folder with `libSwiftInProcPluginServer.dylib` and the compiler plugins. ``BuildArgs`` plans the command lines. You run them.

- The arguments are written for Swift compiler `swiftlang-6.4.2.1.9` (``ToolchainInfo/swiftVersion``). Another version hasn't been tried.
- The compile arguments are for the Swift frontend, without `-frontend`.
- The link arguments are for an `ld64.lld`-style linker, without the program name.
- The compiler's output can go to AgentKit's `DiagnosticsParser.parse(log:snapshotDir:)`, which turns it into diagnostics.

```swift
/// Your compiler and linker. The package plans their arguments and never runs them.
public protocol Toolchain: Sendable {
    func compile(_ arguments: [String]) throws
    func link(_ arguments: [String]) throws
}

/// The folders your app ships and writes to.
public struct ToolchainFolders: Sendable {
    public let resources: URL
    public let frameworks: URL
    public let caches: URL

    public init(resources: URL, frameworks: URL, caches: URL) {
        self.resources = resources
        self.frameworks = frameworks
        self.caches = caches
    }
}

/// Compiles and links `sources` for this device into the executable at `output`.
public func buildExecutable(sources: [URL], moduleName: String, output: URL, folders: ToolchainFolders,
                            toolchain: any Toolchain, host: BuildHost) throws {
    let layout = ToolchainLayout(
        resources: folders.resources, frameworks: folders.frameworks,
        sdks: SDKLocator(sdkRoot: SDKLocator.defaultRoot(), bundleResources: folders.resources),
        runtimeCache: folders.caches, host: host)
    let target = layout.resolveTarget(platform: .device, deviceOS: ProcessInfo.processInfo.operatingSystemVersion)
    let stamps = ToolchainInfo.stamps(info: Bundle.main.infoDictionary ?? [:], executable: Bundle.main.executableURL,
                                      resources: folders.resources, frameworks: folders.frameworks)
    let environment = try layout.environment(
        platform: .device, minOS: target.minOS, sdkVersion: target.sdkVersion,
        moduleCache: ModuleCachePath.url(caches: folders.caches, target: "device", sdkVersion: target.sdkVersion),
        compilerID: ToolchainInfo.compilerID(stamps: stamps))
    let object = output.appendingPathExtension("o")
    try toolchain.compile(BuildArgs.frontend(sources: sources, moduleName: moduleName, env: environment,
                                             output: object.path))
    try toolchain.link(BuildArgs.link(object: object.path, output: output.path, env: environment))
}
```

``BuildOptions`` adds search paths, frameworks and `rpath`s for code that links against your app's own frameworks. Every value in it must come from your app, never from a project: the linker expands a value that starts with `@` and names a file that exists.

## Install and run

``GuestBundleAssembler`` makes the `.app` folder from the executable and an `Info.plist` you supply. ``GuestInstaller`` puts it where a LiveContainer-based runtime looks for it; its `root` is your app's Documents folder.

In the process that runs the app, start the capture before the app's code. AgentKit's `GuestCaptureLocation` names the folder, and its `GuestCrashReport` reads it.

```swift
/// Call in the process that runs the built app, before the app's code. Output goes to `output.log` and a crash to
/// `crash.txt`, both inside `folder`.
public func startCapture(into folder: URL) -> Bool {
    osw_capture_install(folder.path) == 0
}
```

Screenshots, UI steps and notifications are files that your runtime code and this package pass through that folder. The formats are in [what stays with each app](https://github.com/blackpaw-studio/agentkit-swift/blob/main/docs/agentkitbuild-kept-by-apps.md).

## Show errors

Some errors name your app. An error you read with `localizedDescription` or `message(for:)` already carries the name, taken from the `host` of the code that threw it. Others take `host:` when you turn them into text. ``SDKDownloadError`` is one: it has no `localizedDescription` of its own, so use ``SDKDownloadError/message(host:)``.

``SDKLocatorError``, which a build throws when no SDK is installed, has no text at all: read it as it is and the user gets a generic system message. ``BuildSetupMessage`` puts your sentence in its place.

```swift
/// The person's sentence for an error from a build or an SDK download.
public func errorText(_ error: any Error, host: BuildHost) -> String {
    switch error {
    // No `localizedDescription`: these two need the app's name when they are read.
    case let error as SDKDownloadError: error.message(host: host)
    case let error as GuestNotifyError: error.message(host: host)
    // With no SDK installed, a build throws `SDKLocatorError`, which has no text of its own: say what to do.
    // Every other error keeps its own words.
    default: BuildSetupMessage.message(for: error, sdkMissing: "Download an iOS SDK in Settings, then build again.").user
    }
}
```

## Ship the package's resource bundles

The package's strings and SDK indexes are in resource bundles that the build puts inside your app: `AgentKit_AgentKitBuild.bundle`, and the bundles of the other AgentKit targets. A tool that repackages your app must keep them. Without them the app stops with a fatal error the first time the package looks for one.

## If you build with library evolution

None of the package's public enums is `@frozen`. With `BUILD_LIBRARY_FOR_DISTRIBUTION` set, an exhaustive `switch` over one of them needs `@unknown default`: without it Swift 5 mode warns and Swift 6 mode fails.
