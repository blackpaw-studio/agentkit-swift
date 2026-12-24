import AgentKitBuild

extension BuildHost {
    /// Appwright's names, written out. Tests that expect Appwright's wording, links or identifiers use this host.
    static let appwright = make(
        appName: "Appwright", linkScheme: "appwright", linkHost: "agent",
        backgroundTaskFallbackPrefix: "studio.blackpaw.appwright.agent.", logSubsystem: "studio.blackpaw.appwright",
        webUserAgent: "Appwright/1 (+https://github.com/blackpaw-studio/appwright)",
        keychainServicePrefix: "studio.blackpaw.appwright")

    /// A second, made-up host.
    static let sample = make()

    /// The made-up host, with some of its names replaced.
    static func make(appName: String = "Sample Host", linkScheme: String = "samplehost", linkHost: String = "chat",
                     backgroundTaskFallbackPrefix: String = "com.example.sample.agent.",
                     logSubsystem: String = "com.example.sample", webUserAgent: String = "SampleHost/1",
                     keychainServicePrefix: String = "com.example.sample.agent") -> BuildHost {
        do {
            return try BuildHost(appName: appName, linkScheme: linkScheme, linkHost: linkHost,
                                 backgroundTaskFallbackPrefix: backgroundTaskFallbackPrefix, logSubsystem: logSubsystem,
                                 webUserAgent: webUserAgent, keychainServicePrefix: keychainServicePrefix)
        } catch {
            fatalError("a test host was refused: \(error)")
        }
    }
}
