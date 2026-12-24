import Foundation
import Testing
@testable import AgentKitBuild

/// Resume, or Download, tapped before a cancel is done: it waits for the old transfer to end, then deletes what that fetched.
@MainActor @Suite struct SDKStartDuringCancelTests {
    private struct Bytes: SDKIndexSource { let data: Data; func bytes() async throws -> Data { data } }
    private struct Space: FreeSpaceProvider { func availableBytes(at url: URL) throws -> Int { 1 << 40 } }

    private let dir: TempDir
    private let transport: HeldTransport
    private let files = TappingFileSystem()
    private let model: SDKSetupModel
    private var sdkRoot: URL { dir.url.appendingPathComponent("SDK") }

    init() throws {
        dir = try TempDir("start-during-cancel")
        transport = HeldTransport(data: try SDKFixture.xip())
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

    /// How far the cancel of a paused download has got.
    enum Stage: CaseIterable {
        /// Asked for. The old transfer is over, and nothing of the cancel has run.
        case asked
        /// Waiting for the old transfer, which hasn't ended yet.
        case stopping
        /// Deleting the staged files.
        case deleting
    }

    /// Cancels a paused download, runs `tap` at `stage` of that and lets the cancel go on. Returns how many requests the old
    /// download made.
    private func cancelAPausedDownload(tappingWhen stage: Stage, _ tap: @escaping @MainActor @Sendable () -> Void) async -> Int {
        model.startDownload()
        await transport.waitForFirstCall()
        if stage == .stopping { await transport.holdEndings() }
        model.pause()
        if stage != .stopping { await model.settle() }
        if stage == .deleting { files.onNextRemoval(tap) }
        var calls = await transport.calls
        model.cancel()
        switch stage {
        case .asked: tap()
        case .stopping:
            await transport.waitUntilHeld()
            calls = await transport.calls
            tap()
            await transport.releaseEndings()
        case .deleting:
            while !files.hasTapped, model.phase != .missing { await Task.yield() }
            #expect(files.hasTapped, "the cancel ended without deleting anything")
        }
        return calls
    }

    /// Whether a download makes a request after the first `count`, with the row never saying meanwhile that there is none.
    private func downloadStarts(after count: Int) async -> Bool {
        while await transport.calls <= count {
            guard isDownloading else { return false }
            await Task.yield()
        }
        return isDownloading
    }

    @Test(arguments: Stage.allCases)
    func resumingBeforeTheCancelIsDoneDownloadsAndTheRowSaysSo(stage: Stage) async throws {
        let calls = await cancelAPausedDownload(tappingWhen: stage) { [model] in
            model.resume()
            model.refresh()  // the app came back to the foreground, say
        }
        #expect(await downloadStarts(after: calls), "the row says \(model.phase)")

        await transport.open()
        await model.settle()
        #expect(isInstalled, "ended as \(model.phase)")
    }

    /// Cancelled while it ran. The transport stays shut until the new download asks for something, so the old one can't be
    /// the one that finishes.
    @Test func startingAgainWhileACancelledDownloadUnwindsFinishesTheInstall() async throws {
        model.startDownload()
        await transport.waitForFirstCall()
        await transport.holdEndings()
        model.cancel()
        model.startDownload()
        await transport.waitUntilHeld()
        let calls = await transport.calls

        await transport.releaseEndings()
        #expect(await downloadStarts(after: calls), "the row says \(model.phase)")

        await transport.open()
        await model.settle()
        #expect(isInstalled, "ended as \(model.phase)")
    }

    @Test(arguments: ["cancel", "pause"], Stage.allCases)
    func takingTheNewStartBackLeavesNothingRunningAndNothingFetched(way: String, stage: Stage) async throws {
        _ = await cancelAPausedDownload(tappingWhen: stage) { [model] in
            model.resume()
            if way == "cancel" { model.cancel() } else { model.pause() }
        }
        await transport.open()
        await model.settle()
        #expect(model.phase == .missing)
        #expect(staged.isEmpty, "left: \(staged)")
    }
}

/// `GatedTransport`, except that a cancelled request can be kept from ending: a real one takes a moment to. The request is
/// suspended, never a blocked thread, since a runner with few cores has few threads for every test there is.
private actor HeldTransport: RangeTransport {
    private let gated: GatedTransport
    /// How many requests arrived that weren't cancelled already.
    private(set) var calls = 0
    private var isHolding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var watchers: [CheckedContinuation<Void, Never>] = []

    init(data: Data) { gated = GatedTransport(data: data) }

    func open() async { await gated.open() }
    func waitForFirstCall() async { await gated.waitForFirstCall() }

    func holdEndings() { isHolding = true }

    func releaseEndings() {
        isHolding = false
        held.forEach { $0.resume() }
        held = []
    }

    /// Waits until a cancelled request is being held.
    func waitUntilHeld() async {
        guard held.isEmpty else { return }
        await withCheckedContinuation { watchers.append($0) }
    }

    nonisolated func bytes(url: URL, range: Range<Int>, cookie: AppleDownloadCookie) async throws -> RangeResponse {
        await arrive()
        do { return try await gated.bytes(url: url, range: range, cookie: cookie) } catch is CancellationError {
            await end()
            throw CancellationError()
        }
    }

    private func arrive() { if !Task.isCancelled { calls += 1 } }

    private func end() async {
        guard isHolding else { return }
        await withCheckedContinuation {
            held.append($0)
            watchers.forEach { $0.resume() }
            watchers = []
        }
    }
}

/// The real file system, except that it can have something tapped while it removes a file. It doesn't wait for that: the
/// removal runs in an actor, and waiting there would block a thread every test needs. The tap is queued before the removal
/// returns, so the main actor runs it before whatever its caller does next there.
private final class TappingFileSystem: SDKFileSystem, @unchecked Sendable {
    private let inner = LocalFileSystem()
    private let lock = NSLock()
    private var tap: (@MainActor @Sendable () -> Void)?
    private var isTapped = false

    var hasTapped: Bool { lock.withLock { isTapped } }

    /// Runs `tap` once, at the next removal of something that is there.
    func onNextRemoval(_ tap: @escaping @MainActor @Sendable () -> Void) { lock.withLock { self.tap = tap } }

    func removeItem(_ url: URL) throws {
        let tap = lock.withLock {
            guard inner.fileExists(url) else { return nil as (@MainActor @Sendable () -> Void)? }
            defer { self.tap = nil }
            return self.tap
        }
        if let tap {
            DispatchQueue.main.async {
                MainActor.assumeIsolated(tap)
                self.lock.withLock { self.isTapped = true }
            }
        }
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
