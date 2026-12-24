import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// What two hosts share in storage, and what they never do.
@Suite struct HostStorageTests {
    private static let hosts = [BuildHost.appwright, .sample]

    /// The system stores these for every app, by name: a Keychain item, a background task, whoever opens a link.
    private func systemWideNames(_ host: BuildHost) -> Set<String> {
        let identity = host.agentIdentity, project = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        return Set(["anthropic", "openai", "github", "signing"].map(identity.keychainService) + [
            BackgroundIdentifiers.prefix(bundleID: nil, identity: identity),
            AgentDeepLink.url(projectID: project, identity: identity).absoluteString,
            RunLink.url(projectID: project, host: host).absoluteString,
            identity.logSubsystem,
        ])
    }

    @Test func aSecondHostSharesNoSystemWideNameWithAppwright() {
        #expect(systemWideNames(.appwright).count == 8)
        #expect(systemWideNames(.appwright).isDisjoint(with: systemWideNames(.sample)))
    }

    /// Each host passes its own folder, and nothing is written outside it.
    @Test func anInstallStaysInsideItsHostsFolder() throws {
        let sandbox = try TempDir("host-storage")
        let folders = Self.hosts.map { sandbox.url.appendingPathComponent($0.agentIdentity.linkScheme) }
        let app = try builtApp(in: sandbox.url)
        try GuestInstaller(root: folders[1], host: .sample).install(app: app, bundleId: "com.example.app", stamp: stamp)
        #expect(!FileManager.default.fileExists(atPath: folders[0].path))
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: sandbox.url.path)) == ["Built.app", "samplehost"])
    }

    /// The names inside that folder are the same for every host, "appwright" in one of them included. A name made from
    /// the host would lose the apps of a host that was renamed, or that has them saved already.
    @Test func filesHaveTheSameNamesForEveryHost() throws {
        let sandbox = try TempDir("host-storage")
        let app = try builtApp(in: sandbox.url)
        let names = try Self.hosts.map { host in
            let folder = sandbox.url.appendingPathComponent(host.agentIdentity.linkScheme)
            let guest = try GuestInstaller(root: folder, host: host).install(app: app, bundleId: "com.example.app", stamp: stamp)
            return Set(try FileManager.default.subpathsOfDirectory(atPath: folder.path)
                .map { $0.replacingOccurrences(of: guest.dataUUID, with: "<container>") })
        }
        #expect(names[0].contains(".appwright-containers.plist"))
        #expect(names[0] == names[1])
    }

    private let stamp = SnapshotStamp(inputsDigest: "d", buildNumber: 7, builtAt: Date(timeIntervalSince1970: 0))

    private func builtApp(in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("Built.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let info = ["CFBundleExecutable": "App", "CFBundleVersion": "7"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        return app
    }
}
