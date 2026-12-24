import Foundation
import Testing
@testable import AgentKitBuild

/// An app update can bring another index for a version whose download is half done. The staging directory and its
/// journal are kept, so the new index has to pick up from them, and take nothing over that it didn't ask for.
@Suite struct SDKResumeAcrossIndexesTests {
    private struct Session: AppleSessionProvider {
        func downloadCookie() async throws -> AppleDownloadCookie { AppleDownloadCookie(name: "ADCDownloadAuth", value: "test-cookie")! }
    }
    private struct Bytes: SDKIndexSource { let data: Data; func bytes() async throws -> Data { data } }
    private struct Space: FreeSpaceProvider { let bytes: Int; func availableBytes(at url: URL) throws -> Int { bytes } }

    /// The first request never connects; every later one does.
    private actor FailingFirst: RangeTransport {
        private let failing: FixtureTransport
        private let working: FixtureTransport
        private var hasFailed = false
        private(set) var calls = 0

        init(data: Data) {
            failing = FixtureTransport(data: data, failure: .networkConnectionLost)
            working = FixtureTransport(data: data)
        }

        private func next() -> FixtureTransport {
            calls += 1
            defer { hasFailed = true }
            return hasFailed ? working : failing
        }

        nonisolated func bytes(url: URL, range: Range<Int>, cookie: AppleDownloadCookie) async throws -> RangeResponse {
            try await next().bytes(url: url, range: range, cookie: cookie)
        }
    }

    private struct Release {
        let pin: SDKCatalog.Pin
        let bytes: Data
        let index: SDKIndex
    }

    private static let tbd = "System/Library/Frameworks/Big.framework/Big.tbd"
    private static let header = "System/Library/Frameworks/Big.framework/Headers/Big.h"
    private static let added = "usr/lib/swiftlink/shims/a.h"

    private let dir: TempDir
    private let xip: Data
    private let larger: Release
    private var sdkRoot: URL { dir.url.appendingPathComponent("SDK") }
    private var installed: URL { sdkRoot.appendingPathComponent("iphoneos-99.0") }
    private var staging: StagingArea {
        StagingArea(sdkRoot: sdkRoot, sdkName: "iphoneos", sdkVersion: "99.0", fileSystem: LocalFileSystem())
    }

    init() throws {
        dir = try TempDir("resume")
        xip = try SDKFixture.xip()
        larger = try Self.release(SDKFixture.indexBytes())
    }

    private static func release(_ bytes: Data) throws -> Release {
        let index = try SDKIndex.decode(bytes)
        let pin = SDKCatalog.Pin(sdkName: index.sdkName, sdkVersion: index.sdkVersion,
                                 indexSHA256: sha256Hex(bytes), resourceName: "sample-index")
        return Release(pin: pin, bytes: bytes, index: index)
    }

    /// The fixture index without `paths`, after `edit` has changed any entry that stays.
    private func smallerRelease(without paths: Set<String>, edit: (inout [String: Any]) -> Void = { _ in }) throws -> Release {
        var doc = try #require(try JSONSerialization.jsonObject(with: larger.bytes) as? [String: Any])
        let entries = try #require(doc["entries"] as? [[String: Any]])
        doc["entries"] = entries.filter { !paths.contains($0["path"] as? String ?? "") }.map { entry in
            var entry = entry
            edit(&entry)
            return entry
        }
        var totals = try #require(doc["totals"] as? [String: Any])
        totals["files"] = (doc["entries"] as? [[String: Any]])?.filter { $0["kind"] as? String == "file" }.count
        doc["totals"] = totals
        return try Self.release(JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys]))
    }

    /// One request at a time, so an interrupted run leaves the same files finished every time.
    private func installer(_ release: Release, _ transport: any RangeTransport, retries: Int = 0, freeSpace: Int = 1 << 40,
                           fileSystem: any SDKFileSystem = LocalFileSystem()) -> SDKInstaller {
        let retry = RetryPolicy(delays: Array(repeating: .zero, count: retries), sleep: { _ in })
        return SDKInstaller(loader: SDKIndexLoader(bundled: Bytes(data: release.bytes), remote: nil, pin: release.pin),
                            session: Session(), transport: transport, sdkRoot: sdkRoot, freeSpace: Space(bytes: freeSpace),
                            fileSystem: fileSystem, config: SDKDownloadConfig(concurrency: 1, retry: retry))
    }

    private func status(_ release: Release) -> SDKLocator.Status {
        SDKLocator(sdkRoot: sdkRoot, bundleResources: dir.url.appendingPathComponent("App.app"),
                   catalog: SDKCatalog.Catalog(pins: [release.pin])).status(sdkName: "iphoneos", version: "99.0")
    }

    /// Downloads under `release` until the connection drops inside the second request.
    private func interrupt(_ release: Release) async throws -> InstallJournal {
        let second = FetchPlan.make(index: release.index, journal: InstallJournal())[1]
        let cut = try #require(release.index.chunks.first { $0.i == 14 }).off - second.byteRange.lowerBound
        let dropping = FixtureTransport(data: xip, drops: [second.byteRange.lowerBound: cut])
        await #expect(throws: SDKDownloadError.offline) { try await installer(release, dropping).start() }
        return try staging.loadJournal()
    }

    private func fileNumber(_ url: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int)
    }

    private func staged(_ path: String) -> URL { staging.stagingURL.appendingPathComponent(path) }

    /// The installed tree holds what `release` lists, the directories above it and the manifest: nothing else, and
    /// every file with the listed bytes.
    private func expectInstalled(_ release: Release, sourceLocation: SourceLocation = #_sourceLocation) throws {
        var expected: Set<String> = [StagingArea.manifestName]
        for entry in release.index.entries {
            let parts = entry.path.split(separator: "/")
            for count in 1...parts.count { expected.insert(parts.prefix(count).joined(separator: "/")) }
        }
        let found = try #require(FileManager.default.enumerator(atPath: installed.path)?.allObjects as? [String])
        #expect(Set(found) == expected, sourceLocation: sourceLocation)
        for file in release.index.files {
            let url = installed.appendingPathComponent(file.path)
            #expect(sha256Hex(try Data(contentsOf: url)) == file.sha256, "\(file.path)", sourceLocation: sourceLocation)
            #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular,
                    "\(file.path)", sourceLocation: sourceLocation)
        }
    }

    private func asks(_ ranges: [Range<Int>], forChunk number: Int) throws -> Bool {
        let chunk = try #require(larger.index.chunks.first { $0.i == number })
        return ranges.contains { $0.contains(chunk.off) }
    }

    @Test func aLargerIndexKeepsTheFinishedFilesAndFetchesTheRest() async throws {
        let smaller = try smallerRelease(without: [Self.tbd, Self.added])
        let journal = try await interrupt(smaller)
        let finished: Set<String> = ["SDKSettings.json", Self.header, "usr/lib/data.bin", "usr/lib/zalias.bin"]
        try #require(journal.completed == finished)
        let before = try finished.map { try fileNumber(staging.stagingURL.appendingPathComponent($0)) }
        #expect(status(larger) == .missing)

        let resumed = FixtureTransport(data: xip)
        try await installer(larger, resumed).start()

        // Only what was missing: neither the finished header's chunk nor the finished data file's is asked for again.
        let ranges = await resumed.ranges
        #expect(Set(ranges) == Set(FetchPlan.make(index: larger.index, journal: journal).map(\.byteRange)))
        for chunk in larger.index.chunks where chunk.i == 6 || chunk.i == 12 {
            #expect(!ranges.contains { $0.contains(chunk.off) }, "chunk \(chunk.i)")
        }
        let root = sdkRoot.appendingPathComponent("iphoneos-99.0")
        #expect(try finished.map { try fileNumber(root.appendingPathComponent($0)) } == before, "finished files were rewritten")

        for file in larger.index.files {
            #expect(sha256Hex(try Data(contentsOf: root.appendingPathComponent(file.path))) == file.sha256, "\(file.path)")
        }
        let names = try #require(FileManager.default.enumerator(atPath: sdkRoot.path)?.allObjects as? [String])
        #expect(!names.contains { $0.hasSuffix(".part") || $0.hasSuffix(StagingArea.journalName) })
        #expect(status(larger) == .installed(root, version: "99.0", bytes: larger.index.totals.installedBytes))
        #expect(status(smaller) == .outdated(version: "99.0"))
    }

    /// A smaller index that wrote the .tbd as the archive has it; the larger one rewrites its targets.
    private func rawTbdRelease() throws -> Release {
        let entry = try #require(larger.index.files.first { $0.path == Self.tbd })
        let end = try #require(larger.index.dataEnd(of: entry))
        let raw = try SDKFixture.cpio().subdata(in: (end - (entry.size ?? 0))..<end)
        return try smallerRelease(without: [Self.added]) { edited in
            guard edited["path"] as? String == Self.tbd else { return }
            edited["transform"] = nil
            edited["sha256"] = sha256Hex(raw)
        }
    }

    @Test func aFinishedFileThatDiffersInTheNewIndexIsFetchedAgain() async throws {
        let journal = try await interrupt(rawTbdRelease())
        try #require(journal.completed.contains(Self.tbd))

        try await installer(larger, FixtureTransport(data: xip)).start()

        try expectInstalled(larger)
    }

    @Test func aRetryAfterAFailedFetchStillFetchesTheChangedFile() async throws {
        _ = try await interrupt(rawTbdRelease())
        let offline = FixtureTransport(data: xip, failure: .networkConnectionLost)
        await #expect(throws: SDKDownloadError.offline) { try await installer(larger, offline).start() }

        // Once more, with the first request failing again and retried within the same attempt.
        let flaky = FailingFirst(data: xip)
        try await installer(larger, flaky, retries: 1).start()

        #expect(await flaky.calls > 1)
        try expectInstalled(larger)
    }

    @Test func aFinishedFileTheNewIndexDroppedIsNotInstalled() async throws {
        let journal = try await interrupt(larger)
        let dropped: Set<String> = [Self.header, "usr/lib/data.bin"]
        try #require(dropped.isSubset(of: journal.completed))
        let fewer = try smallerRelease(without: dropped)

        try await installer(fewer, FixtureTransport(data: xip)).start()

        try expectInstalled(fewer)
    }

    /// Files an earlier index or a killed process left without a journal entry, including ones in the way of the new
    /// index's files and directories.
    @Test func leftoversTheNewIndexDoesNotListAreNeitherInstalledNorInTheWay() async throws {
        _ = try await interrupt(larger)
        let files = FileManager.default
        try files.createDirectory(at: staged("usr/old/nested"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: staged("usr/old/nested/gone.h"))
        try Data("old".utf8).write(to: staged("usr/lib/gone.h"))
        try Data("half".utf8).write(to: staged("usr/lib/swift/Foo.swiftmodule.part"))
        try files.createSymbolicLink(atPath: staged("usr/lib/gone").path, withDestinationPath: "swift")
        try files.createSymbolicLink(atPath: staged("usr/lib/dangling").path, withDestinationPath: "nowhere")
        // A directory where a file belongs, and a file where a directory belongs.
        try? files.removeItem(at: staged("usr/lib/swift/Foo.swiftmodule"))
        try files.createDirectory(at: staged("usr/lib/swift/Foo.swiftmodule/inner"), withIntermediateDirectories: true)
        try files.removeItem(at: staged("usr/lib/swiftlink"))
        try Data("old".utf8).write(to: staged("usr/lib/swiftlink"))

        try await installer(larger, FixtureTransport(data: xip)).start()

        try expectInstalled(larger)
    }

    @Test func aDamagedStagedFileIsFetchedAgain() async throws {
        _ = try await interrupt(larger)
        let files = FileManager.default
        // Same length, other bytes; a file that can't be opened; and a link out of staging to the right bytes.
        try Data(repeating: 0, count: 3000).write(to: staged(Self.header))
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: staged(Self.tbd).path)
        let outside = dir.url.appendingPathComponent("outside.bin")
        try files.copyItem(at: staged("usr/lib/data.bin"), to: outside)
        try files.removeItem(at: staged("usr/lib/data.bin"))
        try files.createSymbolicLink(atPath: staged("usr/lib/data.bin").path, withDestinationPath: outside.path)
        let outsideBytes = try Data(contentsOf: outside)

        let resumed = FixtureTransport(data: xip)
        try await installer(larger, resumed).start()

        let ranges = await resumed.ranges
        for chunk in [4, 6, 12] { #expect(try asks(ranges, forChunk: chunk), "chunk \(chunk)") }
        try expectInstalled(larger)
        #expect(try Data(contentsOf: outside) == outsideBytes)
    }

    @Test func anUnchangedIndexKeepsEverythingAndDownloadsNothingAgain() async throws {
        var failing = FailingFileSystem()
        failing.failMove = true
        await #expect(throws: SDKDownloadError.writeFailed) {
            try await installer(larger, FixtureTransport(data: xip), fileSystem: failing).start()
        }
        let paths = larger.index.files.map(\.path)
        let before = try paths.map { try fileNumber(staged($0)) }

        let again = FixtureTransport(data: xip)
        try await installer(larger, again).start()

        #expect(await again.calls == 0)
        #expect(try paths.map { try fileNumber(installed.appendingPathComponent($0)) } == before)
        try expectInstalled(larger)
    }

    /// The journal is `{"completed": [paths]}`, as earlier versions of the app write it and read it.
    @Test func aJournalInTheOldFormatStillResumes() async throws {
        _ = try await interrupt(larger)
        let journal = staged(StagingArea.journalName)
        try Data(#"{"completed":["SDKSettings.json","\#(Self.header)"]}"#.utf8).write(to: journal)
        let kept = try fileNumber(staged(Self.header))

        let offline = FixtureTransport(data: xip, failure: .networkConnectionLost)
        await #expect(throws: SDKDownloadError.offline) { try await installer(larger, offline).start() }
        let written = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: [String]])
        #expect(written.keys.sorted() == ["completed"])
        #expect(written["completed"]?.sorted() == ["SDKSettings.json", Self.header])

        try await installer(larger, FixtureTransport(data: xip)).start()
        #expect(try fileNumber(installed.appendingPathComponent(Self.header)) == kept)
        try expectInstalled(larger)
    }

    @Test func theSizeLeftToDownloadCountsWhatWasThrownAway() async throws {
        let journal = try await interrupt(larger)
        try Data(repeating: 0, count: 3000).write(to: staged(Self.header))
        let kept = InstallJournal(completed: journal.completed.subtracting([Self.header]))
        let left = FetchPlan.make(index: larger.index, journal: kept).reduce(0) { $0 + $1.byteCount }

        let short = installer(larger, FixtureTransport(data: xip), freeSpace: 10)
        await #expect(throws: SDKDownloadError.insufficientStorage(needed: left * 3 / 2, available: 10)) {
            try await short.start()
        }

        var progress = short.progress.makeAsyncIterator()
        let total = larger.index.totals.downloadBytes
        #expect(await progress.next() == SDKInstaller.Progress(completedBytes: total - left, totalBytes: total, phase: .preparing))
    }

    @Test func checkingStagingStopsWhenCancelledAndChangesNothing() async throws {
        let journal = try await interrupt(larger)
        try Data("old".utf8).write(to: staged("usr/lib/gone.h"))
        let (area, index) = (staging, larger.index)

        let check = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await area.reconcile(with: index)
        }

        await #expect(throws: CancellationError.self) { try await check.value }
        #expect(try staging.loadJournal() == journal)
        #expect(FileManager.default.fileExists(atPath: staged("usr/lib/gone.h").path))
    }

    @Test func aKeptFileTakesTheNewIndexsMode() async throws {
        let smaller = try smallerRelease(without: [Self.added]) { edited in
            if edited["path"] as? String == Self.header { edited["mode"] = 0o600 }
        }
        _ = try await interrupt(smaller)

        try await installer(larger, FixtureTransport(data: xip)).start()

        let entry = try #require(larger.index.files.first { $0.path == Self.header })
        let attributes = try FileManager.default.attributesOfItem(atPath: installed.appendingPathComponent(Self.header).path)
        #expect(attributes[.posixPermissions] as? Int == (entry.mode ?? 0o644) & 0o755)
    }
}
