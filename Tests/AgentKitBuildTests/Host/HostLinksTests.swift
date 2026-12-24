import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// Every link a host makes comes back to that host, and another host's link does nothing.
@Suite struct HostLinksTests {
    private let project = UUID()

    // MARK: Run links

    @Test func aRunLinkIsUnderTheHostsScheme() {
        let link = RunLink.url(projectID: project, host: .sample)
        #expect(link.absoluteString == "samplehost://run/\(project.uuidString)")
        #expect(RunLink.projectID(from: link, host: .sample) == project)
    }

    @MainActor @Test func theRouterOpensOnlyItsOwnHostsLinks() {
        let router = RunLinkRouter(host: .sample)
        var opened: [UUID] = []
        router.attach { opened.append($0) }

        #expect(!router.handle(RunLink.url(projectID: project, host: .appwright)))
        #expect(opened.isEmpty)
        #expect(router.handle(RunLink.url(projectID: project, host: .sample)))
        #expect(opened == [project])
    }

    @MainActor @Test func theOpenAppIntentOpensTheAppUnderAnyHost() throws {
        let folder = try TempDir("host-links")
        let store = ProjectStore(root: folder.url)
        let project = try store.create(name: "Alpha")
        let router = RunLinkRouter(host: .sample)
        var opened: [UUID] = []
        router.attach { opened.append($0) }

        try OpenBuiltAppAction(catalog: BuiltAppCatalog(store: store), router: router).perform(projectID: project.id)
        #expect(opened == [project.id])
    }

    // MARK: Guest notifications

    @MainActor @Test func aGuestsNotificationOpensTheHostThatScheduledIt() async throws {
        let center = FakeGuestNotificationCenter()
        center.status = .authorized
        let content = GuestNotificationContent(id: "a", title: "t", subtitle: "", body: "", hasSound: false, badge: nil,
                                               trigger: .interval(5, repeats: false))
        #expect(await GuestNotificationScheduler(center: center, host: .sample).add(content, projectID: project) == nil)
        #expect(center.added.first?.userInfo["deepLink"] == "samplehost://run/\(project.uuidString)")
    }

    // MARK: Certificates

    private final class Certificates: CertificateStore {
        private(set) var saved: [ImportedCertificate] = []
        func save(_ certificate: ImportedCertificate) throws { saved.append(certificate) }
    }

    @Test(arguments: SigningStore.allCases)
    func theStoreIsAskedToAnswerTheHost(_ store: SigningStore) throws {
        let request = CertificateCallback.importURL(for: store, host: .sample)
        let template = try #require(URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
        #expect(template.hasPrefix("samplehost://certificate?"))
    }

    private func claim(_ callback: String) throws -> CertificateImportClaim {
        var gate = CertificateImportGate(store: Certificates(), host: .sample)
        gate.arm()
        return gate.claim(try #require(URL(string: callback)))
    }

    @Test func aCallbackToTheHostIsAccepted() throws {
        let certificate = ImportedCertificate(p12: Data("abc".utf8), password: "pw")
        #expect(try claim("samplehost://certificate?cert=YWJj&password=pw") == .validate(certificate))
    }

    @Test func aCallbackToAnotherHostIsRefused() throws {
        #expect(try claim("appwright://certificate?cert=YWJj&password=pw") == .rejected(.decode(.wrongScheme(appName: "Sample Host"))))
    }
}
