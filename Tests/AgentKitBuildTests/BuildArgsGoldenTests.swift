import AgentKit
import AgentKitBuild
import Foundation
import Testing

/// The compiler and linker argument lists for every mode and output kind, pinned in a fixture. The build cache is salted
/// with them, so any drift rebuilds every user's apps. Re-record only for a deliberate change:
/// `GOLDEN_RECORD=1 swift test --filter BuildArgsGoldenTests`.
@Suite struct BuildArgsGoldenTests {
    @Test func theArgumentListsAreTheRecordedOnes() throws {
        let actual = try Self.render()
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/BuildArgs/argv.txt")
        if ProcessInfo.processInfo.environment["GOLDEN_RECORD"] == "1" {
            try actual.write(to: fixture, atomically: true, encoding: .utf8)
        }
        let expected = try String(contentsOf: fixture, encoding: .utf8)
        #expect(actual.components(separatedBy: "\n=== ") == expected.components(separatedBy: "\n=== "))
    }

    private static func env(testing: String?) -> BuildEnvironment {
        BuildEnvironment(
            triple: "arm64-apple-ios\(testMinOS)-simulator", sdk: "/sdk", resourceDir: "/res", moduleCachePath: "/cache",
            pluginServerPath: "/fw/libSwiftInProcPluginServer.dylib", pluginPath: "/fw",
            linkPlatform: "ios-simulator", minOS: testMinOS, sdkVersion: "27.2", clangRuntime: "/res/clang_rt.a",
            testingFrameworksPath: testing)
    }

    private static func urls(_ names: [String]) -> [URL] { names.map { URL(fileURLWithPath: "/src/\($0)") } }

    private static let modes: [(String, BuildMode)] = [
        ("app", .app), ("tests", .tests), ("preview", .preview(file: "App.swift", index: 0)),
    ]

    private static let settings: [(String, BuildSettings)] = [
        ("default", .default),
        ("targeted", BuildSettings(strictConcurrency: .targeted)),
        ("swift6 release flags", BuildSettings(swiftMode: .six, optimization: .release,
                                               customFlags: ["B_FLAG", "DEBUG", "A_FLAG"])),
    ]

    private static let sources: [(String, [String])] = [
        ("library", ["App.swift", "Model.swift", "Tests/ModelTests.swift", BuildMode.previewMainFileName]),
        ("main.swift", ["main.swift", "Model.swift"]),
    ]

    private static func section(_ title: String, _ args: [String]) -> String {
        "=== \(title) ===\n" + args.map { $0 + "\n" }.joined()
    }

    private static func render() throws -> String {
        let testing = env(testing: "/testing")
        var parts: [String] = []
        for (modeName, mode) in modes {
            for (settingsName, settings) in settings {
                for (sourcesName, names) in sources {
                    let args = try BuildArgs.frontend(sources: urls(names), moduleName: "Demo", env: testing,
                                                      output: "/o/Demo.o", settings: settings, mode: mode)
                    parts.append(section("frontend \(modeName), \(settingsName), \(sourcesName)", args))
                }
            }
            let shimmed = try BuildArgs.frontend(
                sources: urls(["App.swift"]), moduleName: "Demo", env: testing, output: "/o/Demo.o",
                importPaths: ["/m/one", "/m/two"], extraFlags: ["-Xcc", "-fmodule-map-file=/m/module.modulemap"],
                mode: mode)
            parts.append(section("frontend \(modeName), import paths and extra flags", shimmed))
            for (envName, environment) in [("with testing", testing), ("without testing", env(testing: nil))] {
                let link = BuildArgs.link(objects: ["/o/a.o", "/o/b.o"], output: "/o/Demo", env: environment, mode: mode)
                parts.append(section("link \(modeName), two objects, \(envName)", link))
            }
        }
        parts.append(section("link one object", BuildArgs.link(object: "/o/a.o", output: "/o/Demo", env: testing)))
        parts.append(section("module", try BuildArgs.module(
            sources: urls(["A.swift", "B.swift"]), moduleName: "Core", swiftVersion: 6, settings: ["-DFOO"],
            importPaths: ["/pkg/One"], env: testing, objectOut: "/pkg/Core.o", moduleOut: "/pkg/Core.swiftmodule")))
        return parts.joined()
    }
}
