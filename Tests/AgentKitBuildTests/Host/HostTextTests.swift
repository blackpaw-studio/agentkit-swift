import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// Text that names the app says the host's name, whatever it is, and no other app's.
@MainActor @Suite struct HostTextTests {
    /// Names that would break a format string, a quoted string or text in one direction, if any of them were used as one.
    nonisolated static let names = [
        "Sample Host",
        #"100% "Notes" %@ %1$@ %d %n"#,
        #"it's \(this) \n {0}"#,
        "\u{5D4}\u{5D0}\u{5E4}\u{5DC}\u{5D9}\u{5E7}\u{5E6}\u{5D9}\u{5D4}",
        "Notes \u{645}\u{631}\u{62D}\u{628}\u{627} \u{202E}txet",
        "Dev \u{1F469}\u{200D}\u{1F4BB}",
    ]

    @Test(arguments: AppNamedTextTests.localized + AppNamedTextTests.english, names)
    func saysTheNameExactlyAsGiven(_ line: AppNamedTextTests.Line, name: String) throws {
        // The test runner's log prefix is a tag, not prose, so it's the app's link scheme.
        let expected = line.expected.replacingOccurrences(of: "appwright: ", with: "samplehost: ")
            .replacingOccurrences(of: "Appwright", with: name)
        let text = try #require(line.text(.make(appName: name)))

        // Beside a right-to-left value, Foundation puts invisible isolate marks around a localized text's values, so
        // they don't reorder the sentence. Leaving those out, the text is the old one with the name in it.
        #expect(text.filter { $0 != "\u{2068}" && $0 != "\u{2069}" } == expected)
        #expect(text.contains(name) == expected.contains(name))
    }

    // MARK: Nothing names another app

    /// Names of files, symbols and the guest protocol that stay as they are. None is text anyone reads.
    private static var frozenNames: Regex<AnyRegexOutput> {
        get throws { try Regex(#"__[Aa]ppwright\w*|\.appwright-(tests|preview|containers\.plist)|appwrightRunnerError"#) }
    }

    /// The lines of Swift source, comments aside, that write one app's name. A multiline string's lines are all text.
    private static func linesNamingAnApp(_ source: String) throws -> [String] {
        let frozen = try frozenNames
        var isInMultilineString = false
        return source.components(separatedBy: "\n").enumerated().compactMap { number, line in
            let code = isInMultilineString ? line[...] : withoutComment(line)
            if (code.components(separatedBy: #"""""#).count - 1) % 2 == 1 { isInMultilineString.toggle() }
            return code.replacing(frozen, with: "").localizedCaseInsensitiveContains("appwright") ? "\(number + 1): \(line)" : nil
        }
    }

    private static func withoutComment(_ line: String) -> Substring {
        var isQuoted = false, isEscaped = false, previous: Character = " "
        for index in line.indices {
            let character = line[index]
            if character == "\"", !isEscaped { isQuoted.toggle() }
            if !isQuoted, character == "/", previous == "/" { return line[..<line.index(before: index)] }
            isEscaped = character == "\\" && !isEscaped
            previous = character
        }
        return line[...]
    }

    private static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/AgentKitBuild")
    }

    @Test func theSourceWritesNoAppsName() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 100, "the sources weren't found")
        let found = try files.flatMap { file in
            try Self.linesNamingAnApp(try String(contentsOf: file, encoding: .utf8)).map { "\(file.lastPathComponent):\($0)" }
        }
        #expect(found == [], "take a BuildHost and use its appName")
    }

    /// Each app lays out its own settings, so text may say "Settings" but no path to a screen in it.
    @Test(arguments: ["AgentKit", "AgentKitUI", "AgentKitBuild"])
    func theSourceDescribesNoAppsScreens(target: String) throws {
        let screen = try Regex(#"Settings (→|>|›)|Build Settings|Signing & Runtime"#)
        let root = Self.sources.deletingLastPathComponent().appendingPathComponent(target)
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 10, "the sources weren't found")
        let found = try files.flatMap { file in
            try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").filter { Self.withoutComment($0).contains(screen) }
                .map { "\(file.lastPathComponent): \($0)" }
        }
        #expect(found == [])
    }

    @Test func theCatalogNamesNoApp() throws {
        let catalog = try String(contentsOf: Self.sources.appendingPathComponent("Resources/Localizable.xcstrings"), encoding: .utf8)
        #expect(!catalog.localizedCaseInsensitiveContains("appwright"))
    }

    @Test func theSourceCheckSeesTextAndNotComments() throws {
        let caught = [
            #"let a = "Appwright can't""#,
            #"let b = String(localized: "Open // Appwright")"#,
            "let c = \"\"\"\n// Generated by Appwright\n\"\"\"",
            #"let d = "appwright: \(message)""#,
        ]
        for source in caught { #expect(try !Self.linesNamingAnApp(source).isEmpty, "\(source)") }
        let ignored = [
            "/// Appwright's side", #"let a = 1 // Appwright"#, #"let b = ".appwright-tests""#,
            "func __appwrightMain() {}", #"let c = "a \" // b" // Appwright"#,
        ]
        for source in ignored { #expect(try Self.linesNamingAnApp(source) == [], "\(source)") }
    }

    @Test func theWholeTestRunnerNamesNoOtherApp() throws {
        let source = GuestTestMain.source(host: .sample).replacing(try Self.frozenNames, with: "")
        #expect(!source.localizedCaseInsensitiveContains("appwright"))
    }

    // MARK: The host reaches the text

    @Test func aGuestsRefusalIsInTheHostsName() async throws {
        let dir = try TempDir("host-notify")
        let folder = GuestCaptureLocation.directory(container: dir.url, runId: "run")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let token = UUID().uuidString
        try Data(#"{"v":1,"op":"add","id":"a","unsupported":["location"]}"#.utf8)
            .write(to: folder.appendingPathComponent("notify-\(token).json"))

        await GuestNotifyChannel(captureDirectory: folder, projectID: UUID(),
                                 scheduler: GuestNotificationScheduler(center: FakeGuestNotificationCenter(), host: .sample),
                                 isAlive: { true }).scan()

        let reply = try Data(contentsOf: folder.appendingPathComponent("notify-\(token).reply"))
        let object = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect(object["error"] as? String == "Location triggers aren't supported in Sample Host.")
    }

    @Test func aZipsRefusalIsInTheHostsName() throws {
        let dir = try TempDir("host-zip")
        var zip = HostileZip()
        zip.file("a.swift")
        var bytes = zip.bytes()
        // Both entry counts of the end record at their ZIP64 marker.
        for offset in [bytes.count - 14, bytes.count - 13, bytes.count - 12, bytes.count - 11] { bytes[offset] = 0xFF }
        let url = dir.url.appendingPathComponent("in.zip")
        try Data(bytes).write(to: url)

        let error = #expect(throws: ProjectZipError.self) {
            try ProjectZipExtractor.extract(zip: url, to: dir.url.appendingPathComponent("out"), host: .sample)
        }
        #expect(error?.errorDescription?.hasPrefix("The zip uses a feature Sample Host can't read (") == true, "\(String(describing: error))")
    }

    @Test func anIconsBuildWarningIsInTheHostsName() throws {
        let dir = try TempDir("host-icon")
        try Data("not an image".utf8).write(to: dir.url.appendingPathComponent(ProjectRootFile.appIcon.rawValue))

        let warning = ProjectAppIcon.load(in: dir.url, host: .sample).buildWarning
        #expect(warning?.hasSuffix("isn't an image Sample Host can read. Try a PNG or JPEG.") == true, "\(String(describing: warning))")
    }

    @Test func anImportReportIsInTheHostsName() {
        var report = ImportReport()
        report.droppedKeys = [.init(file: .infoPlist, key: "CFBundleName", reason: .setByHost)]
        #expect(report.plainText(host: .sample).contains("Info.plist CFBundleName: Sample Host sets it"))
    }

    @Test func aFailedSDKDownloadIsInTheHostsName() async throws {
        struct Unusable: SDKIndexSource { func bytes() async throws -> Data { Data("not the index".utf8) } }
        struct Space: FreeSpaceProvider { func availableBytes(at url: URL) throws -> Int { 1 << 40 } }
        let dir = try TempDir("host-sdk")
        let pin = SDKCatalog.Pin(sdkName: "iphoneos", sdkVersion: "99.0", indexSHA256: "0", resourceName: "sample-index")
        let session = InMemoryAppleSession()
        session.set(AppleDownloadCookie(name: "ADCDownloadAuth", value: "test-cookie"))
        let sdkRoot = dir.url.appendingPathComponent("SDK")
        let model = SDKSetupModel(
            pin: pin, locator: SDKLocator(sdkRoot: sdkRoot, bundleResources: dir.url, catalog: SDKCatalog.Catalog(pins: [pin])),
            session: session, host: .sample,
            makeInstaller: { session in
                SDKInstaller(loader: SDKIndexLoader(bundled: Unusable(), remote: nil, pin: pin), session: session,
                             transport: FixtureTransport(data: Data()), sdkRoot: sdkRoot, freeSpace: Space(),
                             config: SDKDownloadConfig(concurrency: 1, retry: RetryPolicy(delays: [])), toolchain: .unguarded)
            },
            loadSizes: { nil })

        model.startDownload()
        await model.settle()

        guard case .failed(let problem) = model.phase else { Issue.record("not failed: \(model.phase)"); return }
        #expect(problem.message == "Sample Host couldn't read its list of SDK files. Update Sample Host, then try again.")
    }
}
