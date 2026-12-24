import AgentKit
import AgentKitBuild
import Foundation
import Testing

/// Extra compile and link inputs for a library built against an app's own frameworks.
@Suite struct BuildOptionsTests {
    let env = BuildEnvironment(
        triple: "arm64-apple-ios\(testMinOS)-simulator", sdk: "/sdk", resourceDir: "/res", moduleCachePath: "/cache",
        pluginServerPath: "/fw/libSwiftInProcPluginServer.dylib", pluginPath: "/fw",
        linkPlatform: "ios-simulator", minOS: testMinOS, sdkVersion: "27.2", clangRuntime: "/res/clang_rt.a")
    let sources = ["/src/A.swift", "/src/B.swift"].map(URL.init(fileURLWithPath:))

    private func values(after flag: String, in args: [String]) -> [String] {
        args.indices.dropLast().filter { args[$0] == flag }.map { args[$0 + 1] }
    }

    private func frontend(_ options: BuildOptions, settings: BuildSettings = .default) throws -> [String] {
        try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, output: "/o/Edit1.o",
                               settings: settings, options: options)
    }

    private func link(_ options: BuildOptions) -> [String] {
        BuildArgs.link(objects: ["/o/Edit1.o"], output: "/o/Edit1", env: env, options: options)
    }

    /// Today's exact arguments: an app must build as it did before the options existed.
    @Test func withoutOptionsTheArgumentsAreExactlyTodays() throws {
        let compiled = try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, output: "/o/Edit1.o")
        #expect(compiled == ["-c", "/src/A.swift", "/src/B.swift", "-target", "arm64-apple-ios\(testMinOS)-simulator",
                             "-sdk", "/sdk", "-resource-dir", "/res", "-module-name", "Edit1", "-Onone",
                             "-swift-version", "5", "-module-cache-path", "/cache", "-diagnostic-style", "llvm",
                             "-no-color-diagnostics", "-enable-cross-import-overlays", "-parse-as-library",
                             "-in-process-plugin-server-path", "/fw/libSwiftInProcPluginServer.dylib",
                             "-plugin-path", "/fw", "-o", "/o/Edit1.o"])
        #expect(BuildArgs.link(objects: ["/o/Edit1.o"], output: "/o/Edit1", env: env) == [
            "-arch", "arm64", "-platform_version", "ios-simulator", testMinOS, "27.2", "-syslibroot", "/sdk",
            "-L/sdk/usr/lib/swift", "-rpath", "/usr/lib/swift", "/o/Edit1.o", "-lSystem", "/res/clang_rt.a",
            "-fixup_chains", "-headerpad_max_install_names", "-adhoc_codesign", "-o", "/o/Edit1"])
    }

    @Test func emptyOptionsChangeNothing() throws {
        let settings = BuildSettings(swiftMode: .six, customFlags: ["DEBUG"])
        let plain = try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, output: "/o/Edit1.o",
                                           settings: settings)
        #expect(try frontend(.none, settings: settings) == plain)
        #expect(link(.none) == BuildArgs.link(objects: ["/o/Edit1.o"], output: "/o/Edit1", env: env))
    }

    /// The edit compiles against the frameworks' interfaces (`-F`, and `-I` for a bare module) with the app target's
    /// language settings.
    @Test func compileOptionsSearchTheInterfacesWithTheAppsLanguageSettings() throws {
        let args = try frontend(
            BuildOptions(frameworkSearchPaths: ["/ifaces"], importSearchPaths: ["/modules"], swiftVersion: 6,
                         defines: ["DEBUG", "OUROBOROS", "OUROBOROS"], upcomingFeatures: ["ExistentialAny"],
                         defaultIsolation: "MainActor"),
            settings: BuildSettings(customFlags: ["DEBUG"]))

        #expect(values(after: "-F", in: args) == ["/ifaces"])
        #expect(values(after: "-I", in: args) == ["/modules"])
        #expect(values(after: "-swift-version", in: args) == ["6"])
        #expect(values(after: "-D", in: args) == ["DEBUG", "OUROBOROS"])
        #expect(values(after: "-enable-upcoming-feature", in: args) == ["ExistentialAny"])
        #expect(values(after: "-default-isolation", in: args) == ["MainActor"])
        #expect(args.suffix(2) == ["-o", "/o/Edit1.o"])
    }

    /// The library loads the copies inside the app: linked from the app's Frameworks folder, found at run time through
    /// the app's rpath.
    @Test func linkOptionsLinkTheAppsFrameworksAndAddTheRpaths() {
        let args = link(BuildOptions(linkFrameworkSearchPaths: ["/App.app/Frameworks"], frameworks: ["API", "CommonUI"],
                                     rpaths: ["@executable_path/Frameworks"]))

        #expect(values(after: "-F", in: args) == ["/App.app/Frameworks"])
        #expect(values(after: "-framework", in: args) == ["API", "CommonUI"])
        #expect(values(after: "-rpath", in: args) == ["/usr/lib/swift", "@executable_path/Frameworks"])
        #expect(args.suffix(2) == ["-o", "/o/Edit1"])
    }

    /// The app's frameworks may need another iOS than the device-derived target; the override moves the triple and the
    /// link's platform version together, keeping the simulator suffix.
    @Test func aMinOSOverrideMovesTheTripleAndTheLinkTogether() throws {
        let options = BuildOptions(minOS: "99.0")

        #expect(values(after: "-target", in: try frontend(options)) == ["arm64-apple-ios99.0-simulator"])
        let linked = link(options)
        let at = try #require(linked.firstIndex(of: "-platform_version"))
        #expect(Array(linked[at...(at + 3)]) == ["-platform_version", "ios-simulator", "99.0", "27.2"])
    }

    private func environment(triple: String, minOS: String) -> BuildEnvironment {
        BuildEnvironment(triple: triple, sdk: env.sdk, resourceDir: env.resourceDir, moduleCachePath: env.moduleCachePath,
                         pluginServerPath: env.pluginServerPath, pluginPath: env.pluginPath,
                         linkPlatform: env.linkPlatform, minOS: minOS, sdkVersion: env.sdkVersion,
                         clangRuntime: env.clangRuntime)
    }

    private func target(_ environment: BuildEnvironment, minOS: String) throws -> [String] {
        values(after: "-target", in: try BuildArgs.frontend(
            sources: sources, moduleName: "Edit1", env: environment, output: "o", options: BuildOptions(minOS: minOS)))
    }

    /// The triple can write the version another way than `minOS` does; compile and link still have to agree.
    @Test(arguments: [
        ("arm64-apple-ios18", "18.0", "26.0", "arm64-apple-ios26.0"),
        ("arm64-apple-ios18.0.0-simulator", "18.0", "26.0", "arm64-apple-ios26.0-simulator"),
        ("arm64-apple-ios17.4-macabi", "18.0", "26.0", "arm64-apple-ios26.0-macabi"),
        ("arm64-apple-ios17.0", "18.0", "18.0", "arm64-apple-ios18.0"),
    ])
    func aMinOSOverrideReplacesWhateverVersionTheTripleHolds(
        triple: String, environmentMinOS: String, minOS: String, expected: String
    ) throws {
        #expect(try target(environment(triple: triple, minOS: environmentMinOS), minOS: minOS) == [expected])
    }

    @Test(arguments: ["arm64-apple-ios", "arm64-apple-ios-simulator", "arm64-apple-macosx14.0", "arm64-apple", "t"])
    func aTripleWithoutAnIOSVersionIsLeftAlone(triple: String) throws {
        let environment = environment(triple: triple, minOS: "18.0")
        #expect(try target(environment, minOS: "26.0") == [triple])
        let linked = BuildArgs.link(objects: ["o"], output: "x", env: environment, options: BuildOptions(minOS: "26.0"))
        #expect(values(after: "-platform_version", in: linked) == ["ios-simulator"])
        #expect(linked.contains("26.0"))
    }

    @Test func aMinOSOverrideKeepsSwiftTesting() throws {
        let testing = BuildEnvironment(
            triple: env.triple, sdk: env.sdk, resourceDir: env.resourceDir, moduleCachePath: env.moduleCachePath,
            pluginServerPath: env.pluginServerPath, pluginPath: env.pluginPath, linkPlatform: env.linkPlatform,
            minOS: env.minOS, sdkVersion: env.sdkVersion, clangRuntime: env.clangRuntime,
            testingFrameworksPath: "/testing")
        let options = BuildOptions(minOS: "99.0")
        let compiled = try BuildArgs.frontend(sources: sources, moduleName: "D", env: testing, output: "o",
                                              mode: .tests, options: options)
        let linked = BuildArgs.link(objects: ["o"], output: "x", env: testing, mode: .tests, options: options)

        #expect(values(after: "-F", in: compiled) == ["/testing"])
        #expect(values(after: "-F", in: linked) == ["/testing"])
    }

    @Test func oneThreadWritesOneObject() throws {
        let args = try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, outputs: ["/o/Edit1.o"])

        #expect(values(after: "-o", in: args) == ["/o/Edit1.o"])
        #expect(!args.contains("-num-threads"))
    }

    /// Multi-threaded code generation writes one object per source, so it takes one output per source.
    @Test func threadsGenerateOneObjectPerSource() throws {
        let args = try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, outputs: ["/o/0.o", "/o/1.o"],
                                          options: BuildOptions(threads: 4))

        #expect(values(after: "-num-threads", in: args) == ["4"])
        #expect(values(after: "-o", in: args) == ["/o/0.o", "/o/1.o"])
    }

    /// The compiler takes 0 threads as no multithreading and writes only the first object.
    @Test(arguments: [0, -1]) func zeroOrFewerThreadsAreNoThreads(threads: Int) throws {
        let options = BuildOptions(threads: threads)
        let args = try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, outputs: ["/o/Edit1.o"],
                                          options: options)

        #expect(values(after: "-o", in: args) == ["/o/Edit1.o"])
        #expect(!args.contains("-num-threads"))
        #expect(throws: BuildArgsError.outputCount(expected: 1, got: 2)) {
            try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, outputs: ["/o/0.o", "/o/1.o"],
                                   options: options)
        }
    }

    /// An app build leaves `Tests/` out, and the outputs are counted over what it does compile.
    @Test func theOutputsAreCountedOverTheCompiledSources() throws {
        let withTests = sources + [URL(fileURLWithPath: "/src/Tests/ATests.swift")]
        let args = try BuildArgs.frontend(sources: withTests, moduleName: "Edit1", env: env,
                                          outputs: ["/o/0.o", "/o/1.o"], options: BuildOptions(threads: 4))

        #expect(values(after: "-o", in: args) == ["/o/0.o", "/o/1.o"])
    }

    @Test func outputsThatDoNotMatchTheThreadingAreRefused() {
        #expect(throws: BuildArgsError.outputCount(expected: 2, got: 1)) {
            try frontend(BuildOptions(threads: 4))
        }
        #expect(throws: BuildArgsError.outputCount(expected: 1, got: 2)) {
            try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, outputs: ["/o/0.o", "/o/1.o"])
        }
        #expect(throws: BuildArgsError.outputCount(expected: 1, got: 0)) {
            try BuildArgs.frontend(sources: sources, moduleName: "Edit1", env: env, outputs: [])
        }
    }

    /// The compiler and linker take these from an array, with the word after a flag as its value. So each value has to
    /// stay one word, right after its own flag, whatever it holds.
    @Test(arguments: ["-bundle", "", "two words", "line\n-bundle"])
    func aHostileValueStaysTheValueOfItsOwnFlag(value: String) throws {
        let options = BuildOptions(frameworkSearchPaths: [value], importSearchPaths: [value],
                                   linkFrameworkSearchPaths: [value], frameworks: [value], rpaths: [value],
                                   defines: [value], upcomingFeatures: [value], defaultIsolation: value)
        let compiled = try frontend(options)
        for flag in ["-F", "-I", "-D", "-enable-upcoming-feature", "-default-isolation"] {
            #expect(values(after: flag, in: compiled) == [value], "\(flag)")
        }
        #expect(compiled.count == (try frontend(.none)).count + 10)
        let linked = link(options)
        #expect(values(after: "-F", in: linked) == [value])
        #expect(values(after: "-framework", in: linked) == [value])
        #expect(values(after: "-rpath", in: linked) == ["/usr/lib/swift", value])
        #expect(linked.count == link(.none).count + 6)
    }

    /// `minOS` is read by position: inside the triple, and as `-platform_version`'s second value.
    @Test(arguments: ["-bundle", "", "two words", "1\n-bundle"])
    func aHostileMinOSStaysInItsOwnPlaces(value: String) throws {
        let options = BuildOptions(minOS: value)
        let compiled = try frontend(options)
        #expect(values(after: "-target", in: compiled) == ["arm64-apple-ios\(value)-simulator"])
        #expect(compiled.count == (try frontend(.none)).count)
        let linked = link(options)
        let at = try #require(linked.firstIndex(of: "-platform_version"))
        #expect(Array(linked[at...(at + 3)]) == ["-platform_version", "ios-simulator", value, "27.2"])
        #expect(linked.count == link(.none).count)
    }
}
