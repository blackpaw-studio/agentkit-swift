import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// The field names inside records that installed copies of the apps have already saved. A renamed field still compiles,
/// and then a saved certificate can't be read, an installed SDK is gone or a paused download starts over. Each sample is
/// written out by hand as an older version saved it, never made by the code it checks, and each record is also written
/// back, because an older version of the app may read it next.
///
/// If one of these fails, put the old name back. A new name needs a migration, and then a test of that.
@Suite struct FrozenRecordsTests {
    private let dir: TempDir
    init() throws { dir = try TempDir("frozen-records") }

    /// Whether two pieces of JSON hold the same keys and values, whatever their order and layout.
    private static func expectJSON(_ data: Data, equals sample: String, _ name: String = "", sourceLocation: SourceLocation = #_sourceLocation) throws {
        let written = try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary, sourceLocation: sourceLocation)
        let expected = try #require(try JSONSerialization.jsonObject(with: Data(sample.utf8)) as? NSDictionary, sourceLocation: sourceLocation)
        #expect(written == expected, "\(name)", sourceLocation: sourceLocation)
    }

    private func save(_ text: String, at path: String) throws {
        let file = dir.url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func saved(_ path: String) throws -> Data { try Data(contentsOf: dir.url.appendingPathComponent(path)) }

    // MARK: The signing certificate, in the Keychain

    private let certificate = ImportedCertificate(p12: Data([1, 2, 3]), password: "pw")

    @Test func aSavedCertificateIsRead() throws {
        let items = CertificateKeychainTests.FakeKeychainItems()
        items.items = ["signing": Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>p12</key><data>AQID</data><key>password</key><string>pw</string></dict></plist>
            """.utf8)]
        #expect(try CertificateKeychain(items: items).load() == certificate)
    }

    @Test func aCertificateIsSavedWithTheSameFields() throws {
        let items = CertificateKeychainTests.FakeKeychainItems()
        try CertificateKeychain(items: items).save(certificate)
        let item = try #require(items.items["signing"])
        let fields = try #require(try PropertyListSerialization.propertyList(from: item, format: nil) as? NSDictionary)
        #expect(fields == ["p12": Data([1, 2, 3]), "password": "pw"])
    }

    // MARK: Downloaded SDKs

    private var area: StagingArea {
        StagingArea(sdkRoot: dir.url, sdkName: "iphoneos", sdkVersion: "27.2", fileSystem: LocalFileSystem())
    }
    private let manifest = SDKManifest(sdkName: "iphoneos", sdkVersion: "27.2", indexSHA256: "abc", files: 12, installedBytes: 345)
    private let manifestSample = #"{"sdkName":"iphoneos","sdkVersion":"27.2","indexSHA256":"abc","files":12,"installedBytes":345}"#

    @Test func anInstalledSDKIsFound() throws {
        try save(manifestSample, at: "iphoneos-27.2/.sdk-manifest.json")
        #expect(try area.installedManifest() == manifest)
    }

    @Test func anInstalledSDKIsRecordedWithTheSameFields() throws {
        _ = try area.prepare()
        try area.saveJournal(InstallJournal())
        try area.commit(manifest)
        try Self.expectJSON(saved("iphoneos-27.2/.sdk-manifest.json"), equals: manifestSample)
    }

    @Test func aPausedDownloadContinues() throws {
        try save(#"{"completed":["usr/lib/a.tbd"]}"#, at: ".staging-iphoneos-27.2/.install-journal.json")
        #expect(try area.loadJournal().completed == ["usr/lib/a.tbd"])
    }

    @Test func aPausedDownloadIsRecordedWithTheSameFields() throws {
        _ = try area.prepare()
        try area.saveJournal(InstallJournal(completed: ["usr/lib/a.tbd"]))
        try Self.expectJSON(saved(".staging-iphoneos-27.2/.install-journal.json"), equals: #"{"completed":["usr/lib/a.tbd"]}"#)
    }

    /// A replaced SDK is about a gigabyte. Under another prefix, one that an older version set aside would never be deleted.
    @Test func aReplacedSDKIsSetAsideAndDeletedUnderTrash() throws {
        try save("old", at: "iphoneos-27.2/marker")
        try area.trashInstalled()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.path).allSatisfy { $0.hasPrefix(".trash-") })

        try save("older", at: ".trash-6F9619FF-8B86-D011-B42D-00C04FC964FF/marker")
        try area.emptyTrash()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.path).isEmpty)
    }

    // MARK: Installed builds and projects

    private let bundleID = "com.example.app"
    /// `builtAt` counts seconds from 2001, and `projectInfoPlist` is base64.
    private let stampSample = #"{"inputsDigest":"d1","buildNumber":7,"builtAt":1000,"projectInfoPlist":"AQID"}"#
    private let stamp = SnapshotStamp(inputsDigest: "d1", buildNumber: 7, builtAt: Date(timeIntervalSinceReferenceDate: 1000),
                                      projectInfoPlist: Data([1, 2, 3]))

    private func install(_ stamp: SnapshotStamp?) throws -> GuestInstaller {
        try save("""
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>CFBundleExecutable</key><string>App</string>
            <key>CFBundleVersion</key><string>7</string></dict></plist>
            """, at: "Built.app/Info.plist")
        let installer = GuestInstaller(root: dir.url.appendingPathComponent("Documents"), host: .appwright)
        try installer.install(app: dir.url.appendingPathComponent("Built.app"), bundleId: bundleID, stamp: stamp)
        return installer
    }

    @Test func anInstalledBuildsStampIsRead() throws {
        let installer = try install(nil)
        try save(stampSample, at: "Documents/Pristine/com.example.app.json")
        #expect(try installer.pristine(bundleId: bundleID).stamp == stamp)
    }

    /// Stamps from before projects could have an `Info.plist`.
    @Test func aStampWithoutAnInfoPlistIsRead() throws {
        let installer = try install(nil)
        try save(#"{"inputsDigest":"d1","buildNumber":7,"builtAt":1000}"#, at: "Documents/Pristine/com.example.app.json")
        #expect(try installer.pristine(bundleId: bundleID).stamp
            == SnapshotStamp(inputsDigest: "d1", buildNumber: 7, builtAt: Date(timeIntervalSinceReferenceDate: 1000)))
    }

    @Test func anInstalledBuildsStampIsSavedWithTheSameFields() throws {
        _ = try install(stamp)
        try Self.expectJSON(saved("Documents/Pristine/com.example.app.json"), equals: stampSample)
    }

    /// Starting over would give an export a version that isn't newer than the last one.
    @Test func theExportCountContinues() throws {
        try save(#"{"last":4}"#, at: "export-sequence.json")
        #expect(try ProjectStore.nextExportSequence(in: dir.url) == 5)
        try Self.expectJSON(saved("export-sequence.json"), equals: #"{"last":5}"#)
    }

    // MARK: Shared projects, which other people's copies of the app import

    private let sharedSample = """
        {"formatVersion":2,"name":"Weather","icon":{"symbol":"cloud","tint":"teal"},"template":"list","displayName":"Sky",
         "bundleID":"com.example.weather",
         "build":{"swiftMode":6,"strictConcurrency":"complete","optimization":"release","customFlags":["DEMO"],"sdkVersion":"27.3"},
         "allowedDomains":["api.example.com"],"fileOrder":["App.swift"],"assetOrder":["logo.png"],
         "origin":{"repo":"example/weather","ref":"main","sha":"0123abc","subdir":"App"}}
        """

    @Test func aSharedProjectIsRead() throws {
        let project = try JSONDecoder().decode(SharedProjectManifest.self, from: Data(sharedSample.utf8))
        #expect(project.droppedFields.isEmpty && project.hasManifestMarker)
        #expect(project.formatVersion == 2 && project.name == "Weather" && project.displayName == "Sky")
        #expect(project.icon == AppIcon(symbol: "cloud", tint: .teal) && project.template == .list)
        #expect(project.bundleID == "com.example.weather" && project.allowedDomains == ["api.example.com"])
        #expect(project.build == BuildSettings(swiftMode: .six, strictConcurrency: .complete, optimization: .release,
                                               customFlags: ["DEMO"], sdkVersion: "27.3"))
        #expect(project.fileOrder == ["App.swift"] && project.assetOrder == ["logo.png"])
        #expect(project.origin == ProjectOrigin(repo: "example/weather", ref: "main", sha: "0123abc", subdir: "App"))
        try Self.expectJSON(JSONEncoder().encode(project), equals: sharedSample)
    }

    /// Version 1 had no `formatVersion` and only these three fields.
    @Test func aProjectSharedByTheFirstVersionIsRead() throws {
        let sample = #"{"name":"Weather","icon":{"symbol":"cloud","tint":"teal"},"template":"list"}"#
        let project = try JSONDecoder().decode(SharedProjectManifest.self, from: Data(sample.utf8))
        #expect(project.formatVersion == 1 && project.name == "Weather" && project.template == .list && project.hasManifestMarker)
        #expect(project.icon == AppIcon(symbol: "cloud", tint: .teal) && project.droppedFields.isEmpty)
    }

    // MARK: Index files and diagnostic results

    /// The record of a permissions check, from what the checked app printed. `OSWPROBE` lines come from that app.
    @Test func aPermissionsCheckIsReadAndSavedWithTheSameFields() throws {
        let step = #"{"step":"camera","statusBefore":"notDetermined","prompted":true,"authorization":"authorized","works":true,"detail":"ok","elapsedMs":5}"#
        let header = FrameworkProbeCollector.Header(startedAt: Date(timeIntervalSince1970: 0), osVersion: "27.2", deviceModel: "iPhone",
                                                    buildSeconds: 1.5, coldModuleCache: true, buildFailed: false)
        try FrameworkProbeCollector.collect(log: Data("OSWPROBE \(step)\nOSWPROBE {\"done\":true}\n".utf8), header: header, into: dir.url)
        try Self.expectJSON(saved("fwprobe.json"), equals: """
            {"schema":1,"startedAt":"1970-01-01T00:00:00Z","osVersion":"27.2","deviceModel":"iPhone","buildSeconds":1.5,
             "coldModuleCache":true,"buildFailed":false,"finished":true,"steps":[\(step)]}
            """)
        #expect(try saved("fwprobe.jsonl") == Data("OSWPROBE \(step)\nOSWPROBE {\"done\":true}\n".utf8))
    }

    /// The names the checked app prints for its steps. A step with another name is skipped.
    @Test func everyPermissionStepKeepsItsName() {
        let names = Dictionary(uniqueKeysWithValues: FrameworkProbeStepName.allCases.map { ($0, $0.rawValue) })
        #expect(names == [.camera: "camera", .microphone: "microphone", .photos: "photos", .location: "location", .speech: "speech"])
    }

    struct Sample: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let json: String
        let rewritten: @Sendable () throws -> Data

        init<Record: Codable>(_ type: Record.Type, _ json: String) {
            testDescription = "\(type)"
            self.json = json
            rewritten = { try JSONEncoder().encode(JSONDecoder().decode(type, from: Data(json.utf8))) }
        }
    }

    /// Reading a sample and writing it back gives the same JSON, so no field was renamed, lost or added.
    /// The index is made by a script and ships in each app. The rest are results that a host saves for its own checks.
    static let samples: [Sample] = [
        Sample(SDKIndex.self, """
            {"format":1,"sdkName":"iphoneos","sdkVersion":"27.2","xcodeBuild":"27A1","sdkPrefix":"SDKs/iPhoneOS.sdk",
             "xip":{"url":"https://example.com/a.xip","size":100,"contentOffset":10,"contentLength":80},
             "totals":{"downloadBytes":50,"installedBytes":60,"files":1},
             "chunks":[{"i":3,"off":11,"clen":20,"ulen":30,"uoff":40,"raw":true}],
             "entries":[{"path":"usr","kind":"dir","mode":493},
                        {"path":"usr/b.tbd","kind":"symlink","target":"a.tbd"},
                        {"path":"usr/a.tbd","kind":"file","mode":420,"chunk":3,"hdr":41,"size":5,"sha256":"abc","src":"old/a.tbd",
                         "transform":"tbd-arm64"}]}
            """),
        Sample(PackagedAssets.self, #"{"names":["logo.png"],"totalBytes":3}"#),
        Sample(SweepReport.self, #"{"didRun":true,"removedBundleIDs":["a"],"removedContainers":2,"failedBundleIDs":["b"]}"#),
        Sample(E2EBuild.self, """
            {"name":"first","succeeded":false,"errorCount":1,"firstErrorFile":"A.swift","firstErrorLine":4,"hasGuest":true,
             "launched":true,"footprintAfterBytes":9}
            """),
        Sample(E2ECrash.self, #"{"recordedOutcome":"crashed","hasLastExit":true}"#),
        Sample(E2ESheetLaunch.self, #"{"coverOnScreenAfterLaunch":true,"coverOnScreenAfterShowApp":true}"#),
        Sample(E2ERebuildRace.self, #"{"liveGuestsAfterLateStart":1,"newestGuestAlive":true}"#),
        Sample(E2ECoverRecovery.self, #"{"coverOnScreenAfterLongAlert":true,"coverOnScreenAfterSheetDismissed":true}"#),
        Sample(Gate0Run.self, #"{"index":1,"frontendRC":2,"linkRC":3,"canRunAgain":true,"outHash":"abc","footprintAfter":4}"#),
        Sample(Gate0Verdict.self, #"{"pass":true,"reasons":["r"]}"#),
        Sample(HomeE2EObservations.self, """
            {"setupError":"e","buildsLaunched":true,
             "switchedLaunch":{"outcome":"launched","source":"home","tapToFirstSceneMs":1.5,"hasBuildSection":true},
             "replacedOutcome":"r","liveGuestsAfterSwitch":1,"catalogOrder":["A","B"],
             "removeApp":{"bundleExistedBefore":true,"dataExistedBefore":true,"tileGone":true,"bundleGone":true,"dataGone":true},
             "deleteProject":{"bundleExistedBefore":true,"dataExistedBefore":true,"tileGone":true,"bundleGone":true,"dataGone":true},
             "parity":[{"name":"n","expected":"x","build":"b","home":"h"}],
             "deleteDuringLaunch":{"refusedWithLaunchInProgress":true,"bundleIntactWhileHeld":true,"launchCompleted":true,
                                   "removedAfterRelease":true,"projectKeptWhenRefused":true},
             "deleteWhileExiting":{"launchOutcome":"o","launchFailedAsBeingDeleted":true,"removalRefused":true,"bundleIntact":true,
                                   "liveGuestsAfter":2},
             "projectGoneAfterDelete":true,"preLaunchLogHasPreflightLine":true}
            """),
    ]

    @Test(arguments: samples) func isReadAndWrittenWithTheSameFields(_ sample: Sample) throws {
        try Self.expectJSON(sample.rewritten(), equals: sample.json, sample.testDescription)
    }
}
