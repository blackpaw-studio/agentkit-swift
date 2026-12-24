import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// A host states every name. One it could forget would leave its app writing under Appwright's.
@Suite struct BuildHostTests {
    /// The API keys Appwright's users have saved are found through these names.
    @Test func appwrightsNamesAreTheOnesAgentKitDefaultsTo() {
        #expect(BuildHost.appwright.agentIdentity == AgentIdentity())
    }

    @Test func itsNamesReachAgentKitUnchanged() throws {
        let host = try BuildHost(appName: "Café Notes", linkScheme: "cafe-notes+dev", linkHost: "chat",
                                 backgroundTaskFallbackPrefix: "com.example.Cafe_Notes.agent.", logSubsystem: "CafeNotes",
                                 webUserAgent: "Café/1 (+https://example.com)", keychainServicePrefix: "com.example.cafe-notes.agent")
        #expect(host.agentIdentity == AgentIdentity(
            appName: "Café Notes", linkScheme: "cafe-notes+dev", linkHost: "chat",
            backgroundTaskFallbackPrefix: "com.example.Cafe_Notes.agent.", logSubsystem: "CafeNotes",
            webUserAgent: "Café/1 (+https://example.com)", keychainServicePrefix: "com.example.cafe-notes.agent"))
    }

    // MARK: Refused

    private static let good: [BuildHost.Name: String] = [
        .appName: "Sample Host", .linkScheme: "samplehost", .linkHost: "chat",
        .backgroundTaskFallbackPrefix: "com.example.sample.agent.", .logSubsystem: "com.example.sample",
        .webUserAgent: "SampleHost/1", .keychainServicePrefix: "com.example.sample",
    ]

    private func host(_ name: BuildHost.Name, _ value: String) throws(BuildHost.InvalidName) -> BuildHost {
        let names = Self.good.merging([name: value]) { $1 }
        return try BuildHost(
            appName: names[.appName]!, linkScheme: names[.linkScheme]!, linkHost: names[.linkHost]!,
            backgroundTaskFallbackPrefix: names[.backgroundTaskFallbackPrefix]!, logSubsystem: names[.logSubsystem]!,
            webUserAgent: names[.webUserAgent]!, keychainServicePrefix: names[.keychainServicePrefix]!)
    }

    @Test(arguments: BuildHost.Name.allCases, ["", " ", "a\nb", "a\u{0}b"])
    func noNameIsBlankOrHasControlCharacters(_ name: BuildHost.Name, _ value: String) {
        #expect(throws: BuildHost.InvalidName(name: name, value: value)) { try host(name, value) }
    }

    /// The names that identifiers are made of. The app's name and User-Agent are only text, and may have a slash.
    @Test(arguments: [BuildHost.Name.linkScheme, .linkHost, .backgroundTaskFallbackPrefix, .logSubsystem, .keychainServicePrefix],
          ["..", ".", "../other", "com/example", "com\\example", "com..example", ".com.example", "com example", "com.exámple"])
    func identifiersHaveNoPathInThem(_ name: BuildHost.Name, _ value: String) {
        #expect(throws: BuildHost.InvalidName(name: name, value: value)) { try host(name, value) }
        #expect(throws: BuildHost.InvalidName(name: name, value: value + ".")) { try host(name, value + ".") }
    }

    /// The project's ID is added right after the prefix, and the app's Info.plist permits `<bundle ID>.agent.*`.
    @Test func theBackgroundPrefixEndsWithADot() {
        #expect(throws: BuildHost.InvalidName.self) { try host(.backgroundTaskFallbackPrefix, "com.example.sample.agent") }
    }

    @Test(arguments: ["1app", "+app", "my_app", "app:"])
    func theSchemeIsOneAURLCanHave(_ scheme: String) {
        #expect(throws: BuildHost.InvalidName.self) { try host(.linkScheme, scheme) }
    }

    /// Those two already mean something under the app's scheme: an agent link would open an app, or drop a certificate.
    @Test(arguments: ["run", "certificate", "Run"])
    func agentLinksDontUseTheHostsOfOtherLinks(_ linkHost: String) {
        #expect(throws: BuildHost.InvalidName.self) { try host(.linkHost, linkHost) }
    }

    @Test func theErrorSaysWhichNameIsWrong() {
        #expect("\(BuildHost.InvalidName(name: .linkScheme, value: "my app"))" == #"BuildHost: "my app" can't be the linkScheme"#)
    }
}
