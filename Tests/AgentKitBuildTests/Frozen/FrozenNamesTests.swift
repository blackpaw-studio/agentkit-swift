import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// Names that installed copies of the apps already have on disk, in `UserDefaults` or in the Keychain. Changing one loses
/// what it holds: a renamed key forgets a setting, a renamed folder orphans gigabytes. The literals are written out here
/// on purpose, so a rename in the source can't carry them along. Some say "appwright", and they stay that way.
///
/// If one of these fails, put the old name back. A new name needs a migration, and then a test of that.
@Suite struct FrozenNamesTests {
    /// Settings, each through the type that saves it.
    @MainActor @Suite final class Settings {
        private let suite = "FrozenNamesTests.\(UUID().uuidString)"
        private let defaults: UserDefaults

        init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }
        deinit { UserDefaults().removePersistentDomain(forName: suite) }

        @Test func developerTools() {
            let gate = DeveloperToolsGate(storage: defaults, isAlwaysVisible: false)
            for _ in 0..<DeveloperToolsGate.tapsToUnlock { gate.registerVersionTap() }
            #expect(defaults.object(forKey: "developerToolsUnlocked") as? Bool == true)
        }

        @Test func defaultSDK() throws {
            try SDKDefaults(storage: defaults, catalog: .bundled).setDefault("27.2", installed: ["27.2"])
            #expect(defaults.string(forKey: "defaultIOSSDKVersion") == "27.2")
        }

        @Test func welcome() {
            WelcomeFlow(storage: defaults).finish()
            #expect(defaults.object(forKey: "hasCompletedWelcome") as? Bool == true)
        }

        @Test func whatsNew() {
            WhatsNewFlow(entries: [], baselineBuild: 1, currentBuild: 7, storage: defaults).markSeen()
            #expect(defaults.object(forKey: "whatsNewLastSeenBuild") as? Int == 7)
        }

        /// The coordinator's own tests cover when it is written.
        @Test func notificationsRequested() {
            #expect(AgentBackgroundCoordinator.notificationsRequestedKey == "agent.notificationsRequested")
        }

        /// Starting a counter over would hand out build numbers that installed apps already have.
        @Test func buildNumbers() {
            defaults.set(41, forKey: "guestBuildNumber")
            defaults.set(7, forKey: "guestPreviewBuildNumber")
            #expect(BuildCounter.app.next(in: defaults) == 42)
            #expect(BuildCounter.preview.next(in: defaults) == 8)
        }
    }

    /// The signing certificate's Keychain accounts. The service name is the host's.
    @Suite struct Keychain {
        private let certificate = ImportedCertificate(p12: Data([1, 2, 3]), password: "pw")

        @Test func theCertificateIsSavedUnderSigning() throws {
            let items = CertificateKeychainTests.FakeKeychainItems()
            try CertificateKeychain(items: items).save(certificate)
            #expect(Array(items.items.keys) == ["signing"])
        }

        @Test func aCertificateFromAnOlderBuildIsFoundUnderSidestore() throws {
            let items = CertificateKeychainTests.FakeKeychainItems()
            try CertificateKeychain(items: items).save(certificate)
            items.items = ["sidestore": try #require(items.items.values.first)]
            #expect(try CertificateKeychain(items: items).load() == certificate)
        }
    }

    /// What a build is known by between launches.
    @Suite struct Builds {
        @Test func testsAndPreviewsInstallBesideTheApp() {
            #expect(BuildMode.tests.bundleID(for: "com.example.app") == "com.example.app.appwright-tests")
            #expect(BuildMode.preview(file: "A.swift", index: 0).bundleID(for: "com.example.app") == "com.example.app.appwright-preview")
        }

        @Test func moduleCache() {
            let url = ModuleCachePath.url(caches: URL(fileURLWithPath: "/c"), target: "device", sdkVersion: "27.2")
            #expect(url.path == "/c/ModuleCache-device-27.2")
        }

        /// Part of every cached module's key. It changes with the toolchain, and only then: update it here in that change.
        @Test func compilerVersion() {
            #expect(ToolchainInfo.compilerID(stamps: ["1.0/7"]) == "swiftlang-6.4.2.1.9|1.0/7")
        }

        /// The digest saved with each installed build. If it came out different for the same project, every build would
        /// look out of date.
        @Test func inputsDigest() throws {
            let settings = BuildSettings(swiftMode: .five, strictConcurrency: .minimal, optimization: .debug, sdkVersion: "27.2")
            let inputs = BuildInputs(
                bundleID: "com.example.app", settings: settings,
                sources: [.init(name: "App.swift") { Data("@main struct A {}".utf8) }],
                assets: [.init(name: "logo.png") { Data("png".utf8) }],
                pins: [.init(url: "https://example.com/p", tag: "1.0.0", commit: "abc")],
                infoPlist: Data("<plist/>".utf8))
            #expect(try InputsDigest.compute(inputs) == "cfc37dc554891c9dc8c91b87e7d98479bdd03a47de000dbe1b15ccb2961c646e")
        }

        @Test func exportSequence() throws {
            let project = try TempDir("frozen-export")
            #expect(try ProjectStore.nextExportSequence(in: project.url) == 1)
            let saved = try Data(contentsOf: project.url.appendingPathComponent("export-sequence.json"))
            #expect(String(decoding: saved, as: UTF8.self) == #"{"last":1}"#)
        }
    }

    /// Where a built app is installed under the host's Documents folder.
    @Suite struct InstalledApps {
        private let bundleID = "com.example.app"
        private let sandbox: TempDir
        private var documents: URL { sandbox.url.appendingPathComponent("Documents") }

        init() throws { sandbox = try TempDir("frozen-install") }

        @discardableResult
        private func install(fileManager: FileManager = .default) throws -> InstalledGuest {
            let app = sandbox.url.appendingPathComponent("Built.app")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            let info = ["CFBundleExecutable": "App", "CFBundleVersion": "7"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: app.appendingPathComponent("Info.plist"))
            return try GuestInstaller(root: documents, host: .appwright, fileManager: fileManager)
                .install(app: app, bundleId: bundleID, stamp: SnapshotStamp(inputsDigest: "d", buildNumber: 7, builtAt: Date(timeIntervalSince1970: 0)))
        }

        private func exists(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: documents.appendingPathComponent(path).path)
        }

        @Test func app() throws {
            try install()
            #expect(exists("Applications/com.example.app.app/Info.plist"))
        }

        @Test func dataContainer() throws {
            let uuid = try install().dataUUID
            #expect(exists("Data/Application/\(uuid)"))
        }

        @Test func tweaks() throws {
            try install()
            #expect(exists("Tweaks"))
        }

        /// The copy Export reads, and what was recorded with it.
        @Test func pristineCopy() throws {
            try install()
            #expect(exists("Pristine/com.example.app.app/Info.plist"))
            #expect(exists("Pristine/com.example.app.json"))
        }

        /// Without this record a reinstalled app would start with an empty container.
        @Test func containerOwnership() throws {
            let uuid = try install().dataUUID
            let record = try Data(contentsOf: documents.appendingPathComponent(".appwright-containers.plist"))
            #expect(try PropertyListSerialization.propertyList(from: record, format: nil) as? [String: String] == [bundleID: uuid])
        }

        /// The names of half-finished copies. A later version has to recognize one a crash left behind.
        @Test func temporaryNames() throws {
            let recorder = CopyRecorder()
            try install(fileManager: recorder)
            #expect(recorder.copied == [".com.example.app.app.staging"])
            let temporary = try #require(recorder.moved.first)
            #expect(temporary.wholeMatch(of: #/\.com\.example\.app\.app\.[0-9A-F-]{36}\.tmp/#) != nil, "\(temporary)")
        }

        /// Notes the names the installer copies to and moves from.
        private final class CopyRecorder: FileManager, @unchecked Sendable {
            private(set) var copied: [String] = []
            private(set) var moved: [String] = []
            override func copyItem(at source: URL, to destination: URL) throws {
                copied.append(destination.lastPathComponent)
                try super.copyItem(at: source, to: destination)
            }
            override func moveItem(at source: URL, to destination: URL) throws {
                moved.append(source.lastPathComponent)
                try super.moveItem(at: source, to: destination)
            }
        }
    }

    /// The downloaded SDKs, about a gigabyte each, and what is unpacked for them.
    @Suite struct SDKs {
        private let dir: TempDir
        private let area: StagingArea
        private let manifest = SDKManifest(sdkName: "iphoneos", sdkVersion: "27.2", indexSHA256: "a", files: 1, installedBytes: 1)

        init() throws {
            dir = try TempDir("frozen-sdk")
            area = StagingArea(sdkRoot: dir.url, sdkName: "iphoneos", sdkVersion: "27.2", fileSystem: LocalFileSystem())
        }

        private func exists(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: dir.url.appendingPathComponent(path).path)
        }

        @Test func root() {
            #expect(Array(SDKLocator.defaultRoot().pathComponents.suffix(3)) == ["Library", "Application Support", "SDK"])
        }

        /// A download that was paused under one version continues under the next.
        @Test func downloadInProgress() throws {
            _ = try area.prepare()
            #expect(exists(".staging-iphoneos-27.2"))
            _ = try area.testing.prepare()
            #expect(exists(".staging-iphoneos-27.2-testing"))
        }

        @Test func journal() throws {
            let staging = try area.prepare()
            try area.saveJournal(InstallJournal(completed: ["a"]))
            #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [".install-journal.json"])
        }

        @Test func installedManifest() throws {
            _ = try area.prepare()
            try area.saveJournal(InstallJournal())
            try area.commit(manifest)
            #expect(try FileManager.default.contentsOfDirectory(atPath: area.installURL.path) == [".sdk-manifest.json"])
        }

        @Test func linkerRuntime() throws {
            let packed = try (Data("!<arch>\n".utf8) as NSData).compressed(using: .lzfse) as Data
            try packed.write(to: dir.url.appendingPathComponent("lib.a.lzfse"))
            let unpacked = try ClangRuntimeStore(bundled: dir.url, cache: dir.url.appendingPathComponent("Caches"), host: .appwright).path(for: "lib.a")
            #expect(Array(unpacked.pathComponents.suffix(4).prefix(2)) == ["Caches", "ClangRuntime"])
        }
    }

    /// Imports in progress, and the archive a person shares.
    @Suite struct Projects {
        @Test func importStaging() throws {
            let store = ProjectStore(root: URL(fileURLWithPath: "/d/Projects"))
            #expect(ProjectImporter(store: store).stagingRoot.path == "/d/ProjectImports")
        }

        /// A replaced folder is set aside under this name until the new one is in place, and stays there after a crash.
        /// Here it stays because a locked subfolder can't be deleted.
        @Test func folderSetAsideByAReplace() throws {
            let fx = try ImportFixture(suite: "FrozenNamesTests")
            defer { fx.cleanUp() }
            let tree = ImportFixture.shareSourceTree()
            guard case .created(let project) = try fx.importer.commitNew(try fx.importer.stage(try fx.mapping(tree), from: tree)) else {
                Issue.record("not created")
                return
            }
            let folder = fx.store.directory(project.id)
            let setLock = { (path: String, isLocked: Bool) in
                try FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o555 : 0o755],
                                                      ofItemAtPath: folder.appendingPathComponent(path).path)
            }
            var importer = fx.importer
            importer.replaceStepHook = { if $0 == .assets { try setLock("Assets/Sounds", true) } }
            _ = try importer.commitReplace(try fx.importer.stage(try fx.mapping(tree), from: tree), into: project.id)

            let leftover = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasPrefix("Assets.") })
            try setLock("\(leftover)/Sounds", false)
            #expect(leftover.wholeMatch(of: #/Assets\.replaced-[0-9A-F-]{36}/#) != nil, "\(leftover)")
        }

        @Test func sharedArchive() throws {
            let dir = try TempDir("frozen-archive")
            let store = ProjectStore(root: dir.url)
            let project = try store.create(name: "Weather")
            let notes = store.directory(project.id).appendingPathComponent("agent/notes.md")
            try FileManager.default.createDirectory(at: notes.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("a note".utf8).write(to: notes)

            let entries = try SourceArchive.entries(project: project, dir: store.directory(project.id))
            #expect(entries.contains { $0.path == "Weather/notes.md" })
            let manifest = try #require(entries.first { $0.path == "Weather/project.json" })
            guard case .data(let json) = manifest.source else { Issue.record("no manifest data"); return }
            let fields = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            #expect(fields["formatVersion"] as? Int == 2)
        }
    }
}
