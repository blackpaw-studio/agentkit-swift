import Foundation
import Testing
@testable import AgentKitBuild

/// Resume, or Download, tapped while a cancel is still deleting what the old download fetched.
@MainActor @Suite struct SDKStartDuringCancelTests {
    private struct Bytes: SDKIndexSource { let data: Data; func bytes() async throws -> Data { data } }
    private struct Space: FreeSpaceProvider { func availableBytes(at url: URL) throws -> Int { 1 << 40 } }

    private let dir: TempDir
    private let transport: GatedTransport
    private let files = HeldFileSystem()
    private let model: SDKSetupModel
    private var sdkRoot: URL { dir.url.appendingPathComponent("SDK") }

    init() throws {
        dir = try TempDir("start-during-cancel")
        transport = GatedTransport(data: try SDKFixture.xip())
        let pin = SDKCatalog.Pin(sdkName: "iphoneos", sdkVersion: "99.0", indexSHA256: try SDKFixture.indexSHA256(), resourceName: "sample-index")
        let loader = SDKIndexLoader(bundled: Bytes(data: try SDKFixture.indexBytes()), remote: nil, pin: pin)
        let sdkRoot = dir.url.appendingPathComponent("SDK")
        let session = InMemoryAppleSession()
        session.set(AppleDownloadCookie(name: "ADCDownloadAuth", value: "test-cookie"))
        model = SDKSetupModel(
            pin: pin,
            locator: SDKLocator(sdkRoot: sdkRoot, bundleResources: dir.url.appendingPathComponent("App.app"), catalog: SDKCatalog.Catalog(pins: [pin])),
            session: session, host: .appwright,
            makeInstaller: { [transport, files] session in
                SDKInstaller(loader: loader, session: session, transport: transport, sdkRoot: sdkRoot, freeSpace: Space(), fileSystem: files,
                             config: SDKDownloadConfig(concurrency: 2, retry: RetryPolicy(delays: [])))
            },
            loadSizes: { nil })
    }

    private var isDownloading: Bool { if case .downloading(_, _, isPaused: false) = model.phase { true } else { false } }
    private var isInstalled: Bool { if case .installed = model.phase { true } else { false } }
    private var staged: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: sdkRoot.path)) ?? []).filter { $0.contains("staging") }
    }

    /// A paused download whose cancel has got as far as deleting the staged files, and is held there.
    private func holdACancel() async {
        model.startDownload()
        await transport.waitForFirstCall()
        model.pause()
        await model.settle()
        files.hold()
        model.cancel()
        await files.waitUntilHeld()
    }

    @Test func resumingWhileTheFilesAreDeletedDownloadsAndTheRowSaysSo() async throws {
        await holdACancel()
        model.resume()
        model.refresh()  // the app came back to the foreground, say
        #expect(isDownloading, "the tap shows at once: \(model.phase)")

        files.release()
        await transport.waitForCalls(after: 2)
        #expect(isDownloading, "a download runs, and the row says \(model.phase)")

        await transport.open()
        await model.settle()
        #expect(isInstalled, "ended as \(model.phase)")
    }

    /// Here the cancel hasn't started its work, so it would find the new download and stop that one.
    @Test func resumingStraightAfterCancellingFinishesTheInstall() async throws {
        model.startDownload()
        await transport.waitForFirstCall()
        model.pause()
        await model.settle()

        model.cancel()
        model.resume()
        await transport.open()
        await model.settle()
        #expect(isInstalled, "ended as \(model.phase)")
    }

    /// Cancelled while it ran, so the old transfer hasn't stopped yet when the new start is asked for. The transport stays
    /// shut until the cancel is deleting files, so the old download can't be the one that finishes.
    @Test func startingAgainWhileACancelledDownloadUnwindsFinishesTheInstall() async throws {
        model.startDownload()
        await transport.waitForFirstCall()

        files.hold()
        model.cancel()
        model.startDownload()
        await files.waitUntilHeld()
        #expect(isDownloading, "the old transfer has ended, and the row says \(model.phase)")

        files.release()
        await transport.open()
        await model.settle()
        #expect(isInstalled, "ended as \(model.phase)")
    }

    @Test(arguments: ["cancel", "pause"])
    func takingTheNewStartBackLeavesNothingRunningAndNothingFetched(way: String) async throws {
        await holdACancel()
        model.resume()
        if way == "cancel" { model.cancel() } else { model.pause() }

        files.release()
        await transport.open()
        await model.settle()
        #expect(model.phase == .missing)
        #expect(staged.isEmpty, "left: \(staged)")
    }
}

/// The real file system, except that a removal can be held before it happens.
private final class HeldFileSystem: SDKFileSystem, @unchecked Sendable {
    private let inner = LocalFileSystem()
    private let lock = NSLock()
    private var isHolding = false
    private let gate = DispatchSemaphore(value: 0)
    private let (held, heldSink) = AsyncStream.makeStream(of: Void.self)

    /// Holds the next removal of something that is there.
    func hold() { lock.withLock { isHolding = true } }
    func waitUntilHeld() async { for await _ in held { return } }
    func release() { gate.signal() }

    func removeItem(_ url: URL) throws {
        let holds = lock.withLock {
            guard isHolding, inner.fileExists(url) else { return false }
            isHolding = false
            return true
        }
        if holds { heldSink.yield(); gate.wait() }
        try inner.removeItem(url)
    }

    func fileExists(_ url: URL) -> Bool { inner.fileExists(url) }
    func createDirectory(_ url: URL) throws { try inner.createDirectory(url) }
    func moveItem(_ from: URL, to: URL) throws { try inner.moveItem(from, to: to) }
    func swapItems(_ a: URL, _ b: URL) throws { try inner.swapItems(a, b) }
    func write(_ data: Data, to url: URL) throws { try inner.write(data, to: url) }
    func read(_ url: URL) throws -> Data { try inner.read(url) }
    func contentsOfDirectory(_ url: URL) throws -> [URL] { try inner.contentsOfDirectory(url) }
}
