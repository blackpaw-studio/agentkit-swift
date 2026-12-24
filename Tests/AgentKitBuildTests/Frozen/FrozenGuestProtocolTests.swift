import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// The names a built app and its host exchange. The other end is code this package can't see: the hooks a host app adds
/// to the running guest, and the runner compiled into a tests build. Renaming one end still compiles, and then
/// screenshots, UI steps, notifications or test results stop arriving. A change here needs the same change there.
@MainActor @Suite struct FrozenGuestProtocolTests {
    private let token = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
    private let container: TempDir
    private var folder: URL { GuestCaptureLocation.directory(container: container.url, runId: "run") }

    init() throws {
        container = try TempDir("frozen-guest")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ text: String, to name: String) { try? Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
    private func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    @Test func captureFolder() {
        #expect(folder.path == container.url.path + "/Library/Logs/Appwright/run")
    }

    // MARK: UI steps and screenshots

    private struct AnyPicture: ScreenshotProcessing {
        func process(png: Data) throws -> ProcessedShot {
            ProcessedShot(jpeg: EncodedImage(data: png, width: 1, height: 1), blank: false)
        }
    }

    /// Runs one step against a guest that writes `answers` when it is asked, and returns what the guest saw and the result.
    private func run(_ step: AgentRunStep, answers: [String: String]) async -> (seen: [String], result: AgentStepResult?) {
        var seen: [String] = []
        var milliseconds = 0
        let token = token
        let driver = GuestStepDriver(
            captureDirectory: folder, processor: AnyPicture(), makeToken: { token },
            trigger: { _ in
                seen = files()
                for (name, text) in answers { write(text, to: name) }
            },
            isAlive: { true }, isHidden: { false }, tick: { milliseconds += GuestStepDriver.pollMs }, now: { milliseconds })
        let result = await driver.run([step]).results.first
        return (seen, result)
    }

    private let done = #"{"status":"ok","tree":""}"#

    @Test func theStepsAreInReqTokenDotAct() async {
        #expect(await run(.back, answers: [:]).seen == ["req-\(token).act"])
    }

    @Test func theAnswerIsReadFromReqTokenIndexDotJSON() async {
        #expect(await run(.back, answers: ["req-\(token)-0.json": done]).result?.status == .ok)
    }

    @Test func thePictureIsReadFromReqTokenIndexDotPNG() async {
        #expect(await run(.shot, answers: ["req-\(token)-0.json": done, "req-\(token)-0.png": "png"]).result?.shot != nil)
    }

    // MARK: Notifications

    private let center = FakeGuestNotificationCenter()

    private func scan() async {
        await GuestNotifyChannel(captureDirectory: folder, projectID: UUID(),
                                 scheduler: GuestNotificationScheduler(center: center, host: .appwright), isAlive: { true }).scan()
    }

    @Test func aRequestInNotifyTokenDotJSONIsAnsweredInDotReply() async throws {
        write(#"{"v":1,"op":"settings"}"#, to: "notify-\(token).json")
        await scan()
        #expect(files() == ["notify-\(token).reply"])
        let reply = try Data(contentsOf: folder.appendingPathComponent("notify-\(token).reply"))
        #expect(try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])["ok"] as? Bool == true)
    }

    /// The guest could plant a reply. It is found by the same name, and then the request is dropped.
    @Test func aPlantedReplyIsFoundByItsName() async {
        center.status = .authorized
        write(#"{"v":1,"op":"add","id":"a","title":"T","trigger":{"interval":5}}"#, to: "notify-\(token).json")
        write("planted", to: "notify-\(token).reply")
        await scan()
        #expect(center.added.isEmpty)
        #expect(files() == ["notify-\(token).reply"])
    }

    @Test func theRequestFormatIsVersion1() {
        #expect(GuestNotifyRequest.decode(Data(#"{"v":1,"op":"settings"}"#.utf8)) == .success(.settings))
    }

    /// Scheduled notifications outlive the app version that scheduled them, so a tap is read by a later one.
    @Test func whatAScheduledNotificationCarries() throws {
        let project = UUID()
        let content = GuestNotificationContent(id: "a", title: "t", subtitle: "", body: "", hasSound: false, badge: nil,
                                               trigger: .interval(5, repeats: false))
        let userInfo = try GuestNotificationPlan.make(content: content, projectID: project, host: .appwright).get().userInfo
        #expect(Set(userInfo.keys) == ["deepLink", "guestProject"])
        #expect(userInfo["guestProject"] == project.uuidString)
    }

    // MARK: A tests build

    @Test func theAppsEntryPointIsRenamed() throws {
        let environment = BuildEnvironment(
            triple: "t", sdk: "/sdk", resourceDir: "/r", moduleCachePath: "/m", pluginServerPath: "/p", pluginPath: "/p",
            linkPlatform: "2", minOS: "18.0", sdkVersion: "27.2", clangRuntime: "/c", testingFrameworksPath: "/t")
        let arguments = try BuildArgs.frontend(sources: [URL(fileURLWithPath: "/App.swift")], moduleName: "App", env: environment,
                                               output: "/o", mode: .tests)
        let flag = try #require(arguments.firstIndex(of: "-entry-point-function-name"))
        #expect(arguments[flag + 1] == "__appwright_app_main")
        #expect(GuestTestMain.source(host: .appwright).contains(#"__appwrightSymbol("__appwright_app_main")"#))
    }

    @Test func theLaunchVariablesTheRunnerReads() {
        #expect(BuildMode.eventsEnvironmentKey == "OSW_TEST_EVENTS")
        #expect(BuildMode.filterEnvironmentKey == "OSW_TEST_FILTER")
        #expect(GuestTestMain.source(host: .appwright).contains(#"env["OSW_TEST_EVENTS"]"#))
        #expect(GuestTestMain.source(host: .appwright).contains(#"env["OSW_TEST_FILTER"]"#))
    }

    /// The generated runner writes this record and `AgentKit` reads it.
    @Test func aRunnerFailureIsAnAppwrightRunnerErrorRecord() {
        #expect(GuestTestMain.source(host: .appwright).contains(#"["kind": "appwrightRunnerError", "message": message]"#))
        let record = Data(#"{"kind":"appwrightRunnerError","message":"no entry point"}"#.utf8)
        #expect(TestEventReport.parse(record).runnerError == "no entry point")
    }
}
