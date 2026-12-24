import Testing
import Foundation
@testable import AgentKitBuild

private let other = BuildHost.make(appName: "Other", linkScheme: "other")
private let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

/// Run links share the agent links' scheme, so another app's identity reaches them too.
@Suite struct RunLinkIdentityTests {
    @Test func runLinksUseTheIdentitysScheme() {
        let url = RunLink.url(projectID: projectID, host: other)
        #expect(url.absoluteString == "other://run/\(projectID.uuidString)")
        #expect(RunLink.projectID(from: url, host: other) == projectID)
        #expect(RunLink.projectID(from: RunLink.url(projectID: projectID, host: .appwright), host: other) == nil)
    }
}
