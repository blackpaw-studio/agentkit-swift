import Foundation

/// Extra compile and link inputs for a library built against an app's own frameworks. Every field defaults to empty or
/// nil, and `.none` leaves `BuildArgs`' output exactly as it is without options.
public struct BuildOptions: Equatable, Sendable {
    /// Compile `-F`: where the frameworks' interfaces are.
    /// Must come from the host, never from an imported project: the linker expands a value starting with "@" that names
    /// an existing file.
    public let frameworkSearchPaths: [String]
    /// Compile `-I`: bare modules such as a static package's `.swiftmodule` folder (clang module maps nested one
    /// folder down, like `GRDBSQLite/module.modulemap`, are found from the same path).
    /// Must come from the host, never from an imported project: the linker expands a value starting with "@" that names
    /// an existing file.
    public let importSearchPaths: [String]
    /// Link `-F`: where the frameworks the library loads are (the app's own copies).
    /// Must come from the host, never from an imported project: the linker expands a value starting with "@" that names
    /// an existing file.
    public let linkFrameworkSearchPaths: [String]
    /// Link `-framework`.
    /// Must come from the host, never from an imported project: the linker expands a value starting with "@" that names
    /// an existing file.
    public let frameworks: [String]
    /// Link `-rpath`, after the Swift runtime's.
    /// Must come from the host, never from an imported project: the linker expands a value starting with "@" that names
    /// an existing file.
    public let rpaths: [String]
    /// Replaces the environment's deployment target in the triple and the link's platform version. A triple with no iOS
    /// version (`…-ios18.0…`) is left as it is.
    public let minOS: String?
    /// Replaces the settings' `-swift-version`.
    public let swiftVersion: Int?
    /// Compilation conditions added after the settings' own (`-D`), each once.
    public let defines: [String]
    /// `-enable-upcoming-feature`.
    public let upcomingFeatures: [String]
    /// `-default-isolation`, e.g. `MainActor`.
    public let defaultIsolation: String?
    /// `-num-threads`: multi-threaded code generation, which writes one object per source (`BuildArgs.frontend`'s
    /// `outputs`). Zero or less is the same as nil: the compiler takes 0 as no multithreading.
    public let threads: Int?

    public static let none = BuildOptions()

    public init(frameworkSearchPaths: [String] = [], importSearchPaths: [String] = [],
                linkFrameworkSearchPaths: [String] = [], frameworks: [String] = [], rpaths: [String] = [],
                minOS: String? = nil, swiftVersion: Int? = nil, defines: [String] = [], upcomingFeatures: [String] = [],
                defaultIsolation: String? = nil, threads: Int? = nil) {
        self.frameworkSearchPaths = frameworkSearchPaths; self.importSearchPaths = importSearchPaths
        self.linkFrameworkSearchPaths = linkFrameworkSearchPaths; self.frameworks = frameworks; self.rpaths = rpaths
        self.minOS = minOS; self.swiftVersion = swiftVersion; self.defines = defines
        self.upcomingFeatures = upcomingFeatures; self.defaultIsolation = defaultIsolation; self.threads = threads
    }

    /// `threads` when it turns multi-threaded code generation on.
    var codegenThreads: Int? { threads.flatMap { $0 > 0 ? $0 : nil } }

    /// Search paths, language features, isolation and threading for the frontend (the Swift version and defines are
    /// merged into the settings' own flags by `BuildArgs.frontend`).
    var frontendFlags: [String] {
        frameworkSearchPaths.flatMap { ["-F", $0] } + importSearchPaths.flatMap { ["-I", $0] }
            + upcomingFeatures.flatMap { ["-enable-upcoming-feature", $0] }
            + (defaultIsolation.map { ["-default-isolation", $0] } ?? [])
            + (codegenThreads.map { ["-num-threads", String($0)] } ?? [])
    }

    var linkFlags: [String] {
        linkFrameworkSearchPaths.flatMap { ["-F", $0] } + frameworks.flatMap { ["-framework", $0] }
            + rpaths.flatMap { ["-rpath", $0] }
    }

    /// `env` with the deployment target moved to `minOS` in both the triple and the link.
    func environment(_ env: BuildEnvironment) -> BuildEnvironment {
        guard let minOS else { return env }
        return BuildEnvironment(triple: Self.triple(env.triple, iOS: minOS), sdk: env.sdk, resourceDir: env.resourceDir,
                                moduleCachePath: env.moduleCachePath, pluginServerPath: env.pluginServerPath,
                                pluginPath: env.pluginPath, linkPlatform: env.linkPlatform, minOS: minOS,
                                sdkVersion: env.sdkVersion, clangRuntime: env.clangRuntime, compilerID: env.compilerID,
                                testingFrameworksPath: env.testingFrameworksPath, testingSupportPaths: env.testingSupportPaths)
    }

    /// `triple` (`arch-vendor-os[-environment]`) with the version in its `ios` part replaced by `version`, however that
    /// version is written. Any other triple comes back unchanged.
    private static func triple(_ triple: String, iOS version: String) -> String {
        let osIndex = 2, os = "ios"
        var parts = triple.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.indices.contains(osIndex), parts[osIndex].hasPrefix(os),
              parts[osIndex].dropFirst(os.count).first?.isNumber == true else { return triple }
        parts[osIndex] = os + version
        return parts.joined(separator: "-")
    }
}
