import AgentKitBuild
import Foundation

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
