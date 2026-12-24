import AgentKitBuild
import Foundation

/// Your compiler and linker. The package plans their arguments and never runs them.
public protocol Toolchain: Sendable {
    func compile(_ arguments: [String]) throws
    func link(_ arguments: [String]) throws
}

/// The folders your app ships and writes to.
public struct ToolchainFolders: Sendable {
    public let resources: URL
    public let frameworks: URL
    public let caches: URL

    public init(resources: URL, frameworks: URL, caches: URL) {
        self.resources = resources
        self.frameworks = frameworks
        self.caches = caches
    }
}

/// Compiles and links `sources` for this device into the executable at `output`.
public func buildExecutable(sources: [URL], moduleName: String, output: URL, folders: ToolchainFolders,
                            toolchain: any Toolchain, host: BuildHost) throws {
    let layout = ToolchainLayout(
        resources: folders.resources, frameworks: folders.frameworks,
        sdks: SDKLocator(sdkRoot: SDKLocator.defaultRoot(), bundleResources: folders.resources),
        runtimeCache: folders.caches, host: host)
    let target = layout.resolveTarget(platform: .device, deviceOS: ProcessInfo.processInfo.operatingSystemVersion)
    let stamps = ToolchainInfo.stamps(info: Bundle.main.infoDictionary ?? [:], executable: Bundle.main.executableURL,
                                      resources: folders.resources, frameworks: folders.frameworks)
    let environment = try layout.environment(
        platform: .device, minOS: target.minOS, sdkVersion: target.sdkVersion,
        moduleCache: ModuleCachePath.url(caches: folders.caches, target: "device", sdkVersion: target.sdkVersion),
        compilerID: ToolchainInfo.compilerID(stamps: stamps))
    let object = output.appendingPathExtension("o")
    try toolchain.compile(BuildArgs.frontend(sources: sources, moduleName: moduleName, env: environment,
                                             output: object.path))
    try toolchain.link(BuildArgs.link(object: object.path, output: output.path, env: environment))
}
