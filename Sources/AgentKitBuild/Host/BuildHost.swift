import AgentKit
import os

/// The app that uses this package: the names its links, background tasks, logs and saved keys go by.
///
/// Every name has to be given. `AgentIdentity`'s own defaults are one app's names, and an app that took them by accident
/// would share its links and Keychain items with that app. So nothing here falls back to them: give AgentKit
/// `agentIdentity` wherever it takes an `identity:`.
///
/// The names of files and settings aren't here. They are the same for every host, each in its own app's container.
public struct BuildHost: Sendable, Equatable {
    /// The names, checked. Give this same value to AgentKit.
    public let agentIdentity: AgentIdentity

    /// - Parameters:
    ///   - appName: What the app calls itself in text. Anything but blank.
    ///   - linkScheme: The app's own URL scheme, which its Info.plist declares.
    ///   - linkHost: The host of the agent's links, `<linkScheme>://<linkHost>/<project ID>`. Not `run` or `certificate`,
    ///     which are other links' hosts.
    ///   - backgroundTaskFallbackPrefix: What background task identifiers start with when the running bundle ID isn't
    ///     known: `<bundle ID>.agent.`, with the last dot.
    ///   - logSubsystem: The app's log subsystem, usually its bundle ID.
    ///   - webUserAgent: Sent with the agent's own web requests. No email address.
    ///   - keychainServicePrefix: Saved keys are under `<keychainServicePrefix>.<name>`. Changing it loses them.
    /// - Throws: `InvalidName` for the first name that can't be used.
    public init(appName: String, linkScheme: String, linkHost: String, backgroundTaskFallbackPrefix: String,
                logSubsystem: String, webUserAgent: String, keychainServicePrefix: String) throws(InvalidName) {
        let names: KeyValuePairs<Name, String> = [
            .appName: appName, .linkScheme: linkScheme, .linkHost: linkHost,
            .backgroundTaskFallbackPrefix: backgroundTaskFallbackPrefix, .logSubsystem: logSubsystem,
            .webUserAgent: webUserAgent, .keychainServicePrefix: keychainServicePrefix,
        ]
        for (name, value) in names where !name.allows(value) { throw InvalidName(name: name, value: value) }
        agentIdentity = AgentIdentity(appName: appName, linkScheme: linkScheme, linkHost: linkHost,
                                      backgroundTaskFallbackPrefix: backgroundTaskFallbackPrefix, logSubsystem: logSubsystem,
                                      webUserAgent: webUserAgent, keychainServicePrefix: keychainServicePrefix)
    }

    /// The only way this target logs, so every line is under the app's own subsystem.
    func logger(_ category: String) -> Logger { Logger(subsystem: agentIdentity.logSubsystem, category: category) }

    /// Which name was refused. The app's developer reads this, not its user.
    public struct InvalidName: Error, Equatable, Sendable, CustomStringConvertible {
        public let name: Name
        public let value: String

        public var description: String { "BuildHost: \"\(value)\" can't be the \(name.rawValue)" }
    }

    public enum Name: String, CaseIterable, Sendable {
        case appName, linkScheme, linkHost, backgroundTaskFallbackPrefix, logSubsystem, webUserAgent, keychainServicePrefix

        func allows(_ value: String) -> Bool {
            switch self {
            case .appName, .webUserAgent: Self.isText(value)
            case .linkScheme: value.first?.isLetter == true && Self.isDotted(value, of: Self.alphanumerics + "+-")
            case .linkHost: Self.isIdentifier(value) && !Self.otherLinkHosts.contains(value.lowercased())
            case .backgroundTaskFallbackPrefix: value.hasSuffix(".") && Self.isIdentifier(value.dropLast())
            case .logSubsystem, .keychainServicePrefix: Self.isIdentifier(value)
            }
        }

        private static let alphanumerics = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        private static let otherLinkHosts = [RunLink.host, CertificateCallback.host]

        private static func isText(_ value: String) -> Bool {
            !value.allSatisfy(\.isWhitespace) && !value.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }

        private static func isIdentifier(_ value: some StringProtocol) -> Bool { isDotted(value, of: alphanumerics + "-_") }

        /// Parts of `allowed` characters with single dots between them, as in a bundle ID. That leaves out slashes and `..`.
        private static func isDotted(_ value: some StringProtocol, of allowed: String) -> Bool {
            value.split(separator: ".", omittingEmptySubsequences: false)
                .allSatisfy { !$0.isEmpty && $0.allSatisfy(allowed.contains) }
        }
    }
}
