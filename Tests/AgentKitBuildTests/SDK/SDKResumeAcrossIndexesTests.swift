import Foundation
import Testing
@testable import AgentKitBuild

/// An app update can bring a larger index for a version whose download is half done. The staging directory and its
/// journal are kept, so the new index has to pick up from them.
@Suite struct SDKResumeAcrossIndexesTests {
    private struct Session: AppleSessionProvider {
        func downloadCookie() async throws -> AppleDownloadCookie { AppleDownloadCookie(name: "ADCDownloadAuth", value: "test-cookie")! }
    }
    private struct Bytes: SDKIndexSource { let data: Data; func bytes() async throws -> Data { data } }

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
    private func installer(_ release: Release, _ transport: any RangeTransport) -> SDKInstaller {
        SDKInstaller(loader: SDKIndexLoader(bundled: Bytes(data: release.bytes), remote: nil, pin: release.pin),
                     session: Session(), transport: transport, sdkRoot: sdkRoot,
                     config: SDKDownloadConfig(concurrency: 1, retry: RetryPolicy(delays: [])))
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

    /// The larger index can also record other bytes for a file the smaller one finished.
    @Test func aFinishedFileThatDiffersInTheLargerIndexIsFetchedAgain() async throws {
        // The smaller index writes the .tbd as the archive has it; the larger one rewrites its targets.
        let entry = try #require(larger.index.files.first { $0.path == Self.tbd })
        let end = try #require(larger.index.dataEnd(of: entry))
        let raw = try SDKFixture.cpio().subdata(in: (end - (entry.size ?? 0))..<end)
        let smaller = try smallerRelease(without: [Self.added]) { edited in
            guard edited["path"] as? String == Self.tbd else { return }
            edited["transform"] = nil
            edited["sha256"] = sha256Hex(raw)
        }
        let journal = try await interrupt(smaller)
        try #require(journal.completed.contains(Self.tbd))

        try await installer(larger, FixtureTransport(data: xip)).start()

        let installed = try Data(contentsOf: sdkRoot.appendingPathComponent("iphoneos-99.0").appendingPathComponent(Self.tbd))
        withKnownIssue("The journal records paths only, so a finished file isn't checked against the new index") {
            #expect(sha256Hex(installed) == entry.sha256)
        }
    }
}
