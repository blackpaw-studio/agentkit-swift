import AgentKit
import AgentKitBuild
import Foundation
import Testing

/// What Ouroboros's own targets call. This file imports the module without `@testable`, so it stops compiling when one
/// of these names stops being public.
@Suite struct PublicAPITests {
    private let nowhere = URL(fileURLWithPath: "/nonexistent")

    @Test func toolchainStamps() {
        let info = ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "7"]
        #expect(ToolchainInfo.stamps(info: info, executable: nil, resources: nowhere, frameworks: nil) == ["1.0/7", "-", "-", "-"])
        #expect(ToolchainInfo.fileStamp(URL(fileURLWithPath: NSTemporaryDirectory())) != "-")
        #expect(!ToolchainInfo.swiftVersion.isEmpty)
    }

    @Test func moduleCachePath() {
        #expect(ModuleCachePath.url(caches: nowhere, target: "device", sdkVersion: "27.2").deletingLastPathComponent().path == nowhere.path)
    }

    private struct SignedOut: AppleSessionProvider {
        func downloadCookie() async throws -> AppleDownloadCookie { throw SDKDownloadError.sessionExpired }
    }

    /// An installer over the host's own index files, the way an app sets one up.
    @Test func sdkInstallerFromAnIndexFile() async throws {
        let pin = try #require(SDKCatalog.Catalog.bundled.pins.first)
        let loader = SDKIndexLoader(bundled: FileIndexSource(url: nowhere), remote: nil, pin: pin)
        _ = SDKInstaller.live(loader: loader, testingLoader: nil, session: SignedOut(), sdkRoot: nowhere, toolchain: .unguarded)
        await #expect(throws: (any Error).self) { try await loader.load() }
    }

    /// The index files the package ships, for a host's `FileIndexSource`.
    @Test func bundledSDKIndex() throws {
        let pin = try #require(SDKCatalog.Catalog.bundled.pins.first)
        #expect(SDKCatalog.bundledIndexURL(for: pin) != nil)
    }

    /// A host's Keychain, in memory.
    private final class Items: KeychainItems, @unchecked Sendable {
        let lockIdentifier = "PublicAPITests"
        private var saved: [String: Data] = [:]
        func read(account: String) throws -> Data? { saved[account] }
        func write(account: String, data: Data) throws { saved[account] = data }
        func remove(account: String) throws { saved[account] = nil }
    }

    @Test func certificateKeychainOverAHostsItems() throws {
        let certificate = ImportedCertificate(p12: Data([1]), password: "pw")
        let keychain = CertificateKeychain(items: Items())
        try keychain.save(certificate)
        #expect(try keychain.load() == certificate)
    }

    @Test func certificatesForAHost() {
        let gate = CertificateImportGate(store: CertificateKeychain(items: Items()), host: .sample)
        #expect(!gate.isPending)
        #expect(CertificateCallback.importURL(for: .altStore, host: .sample).scheme == "altstore-classic")
        #expect(BuildHost.sample.agentIdentity.appName == "Sample Host")
    }

    @Test func storeCopy() {
        #expect(StoreCopy.openFailed(.sideStore).contains("SideStore"))
        #expect(StoreCopy.retryHint(.store(.altStore)).contains("AltStore"))
    }

    @Test func link() {
        let environment = BuildEnvironment(
            triple: "t", sdk: "/sdk", resourceDir: "/r", moduleCachePath: "/m", pluginServerPath: "/p", pluginPath: "/p",
            linkPlatform: "2", minOS: "18.0", sdkVersion: "27.2", clangRuntime: "/c")
        #expect(BuildArgs.link(object: "/a.o", output: "/a", env: environment)
            == BuildArgs.link(objects: ["/a.o"], output: "/a", env: environment, mode: .app))
    }

    /// A host that compiles with threads plans one object per source the mode keeps.
    @Test func outputsForTheSourcesAModeCompiles() throws {
        let environment = BuildEnvironment(
            triple: "arm64-apple-ios18.0", sdk: "/sdk", resourceDir: "/r", moduleCachePath: "/m", pluginServerPath: "/p",
            pluginPath: "/p", linkPlatform: "2", minOS: "18.0", sdkVersion: "27.2", clangRuntime: "/c",
            testingFrameworksPath: "/testing")
        let app = ["/p/App.swift", "/p/Model.swift"], test = "/p/Tests/ModelTests.swift"
        let sources = [app[0], test, app[1]].map { URL(fileURLWithPath: $0) }
        for (mode, kept) in [(BuildMode.app, app), (.tests, [app[0], test, app[1]])] {
            let compiled = sources.filter(mode.compiles)
            #expect(compiled.map(\.path) == kept)
            let outputs = compiled.indices.map { "/o/\($0).o" }
            let args = try BuildArgs.frontend(sources: sources, moduleName: "M", env: environment, outputs: outputs,
                                              mode: mode, options: BuildOptions(threads: 2))
            #expect(args.suffix(outputs.count * 2) == outputs.flatMap { ["-o", $0] }[...])
        }
    }

    @Test func buildOptions() throws {
        let environment = BuildEnvironment(
            triple: "arm64-apple-ios18.0", sdk: "/sdk", resourceDir: "/r", moduleCachePath: "/m", pluginServerPath: "/p",
            pluginPath: "/p", linkPlatform: "2", minOS: "18.0", sdkVersion: "27.2", clangRuntime: "/c")
        let options = BuildOptions(
            frameworkSearchPaths: ["/i"], importSearchPaths: ["/i"], linkFrameworkSearchPaths: ["/f"], frameworks: ["API"],
            rpaths: ["@executable_path/Frameworks"], minOS: "18.0", swiftVersion: 6, defines: ["X"],
            upcomingFeatures: ["ExistentialAny"], defaultIsolation: "MainActor", threads: 2)
        #expect(options != .none)
        #expect(options.threads == 2 && options.frameworks == ["API"])
        let sources = [URL(fileURLWithPath: "/a.swift"), URL(fileURLWithPath: "/b.swift")]
        let compiled = try BuildArgs.frontend(sources: sources, moduleName: "M", env: environment,
                                              outputs: ["/a.o", "/b.o"], settings: .default, options: options)
        #expect(compiled.suffix(4) == ["-o", "/a.o", "-o", "/b.o"])
        #expect(throws: BuildArgsError.outputCount(expected: 2, got: 1)) {
            try BuildArgs.frontend(sources: sources, moduleName: "M", env: environment, output: "/a.o", options: options)
        }
        // A host builds its own link kinds, such as a dynamic library, on top of the app's link.
        let library = ["-dylib"] + BuildArgs.link(objects: ["/a.o"], output: "/a", env: environment, options: options)
        #expect(library.contains("API"))
    }
}
