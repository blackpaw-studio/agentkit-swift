import Foundation

public enum AgentNotificationEvent: Equatable, Sendable {
    case progress, stopped, cancelled
    case question(count: Int)
    /// The agent waits for the user to approve network access to this domain.
    case networkApproval(domain: String)
    case readyToTest
    /// The model call was cut by the connection while the app was away; the request waits for the user to return.
    case connectionLost
    case done(summary: String)
    case failed(reason: String)
}

public struct AgentNotification: Equatable, Sendable {
    public let title: String
    public let body: String
    /// Groups notifications per project.
    public let threadID: String
    public let deepLink: URL
}

/// Decides which agent events become local notifications. Nothing fires while the app is in the foreground.
public struct AgentNotificationPolicy: Sendable {
    public static let maxBodyLength = 140
    public static let connectionLostBody = String(localized: "Lost the connection. Open the app to continue", bundle: .module)
    public let projectID: UUID
    public let projectName: String
    public let identity: AgentIdentity

    public init(projectID: UUID, projectName: String, identity: AgentIdentity = AgentIdentity()) {
        self.projectID = projectID; self.projectName = projectName; self.identity = identity
    }

    public func decide(_ event: AgentNotificationEvent, appIsForeground: Bool) -> AgentNotification? {
        guard !appIsForeground, let body = body(for: event) else { return nil }
        return AgentNotification(title: projectName, body: body, threadID: projectID.uuidString,
                                 deepLink: AgentDeepLink.url(projectID: projectID, identity: identity))
    }

    private func body(for event: AgentNotificationEvent) -> String? {
        switch event {
        case .progress, .stopped, .cancelled: nil
        case .question(let n): String(localized: "\(n) questions need your answer", bundle: .module)
        case .networkApproval(let domain): String(localized: "Allow network access to \(domain)?", bundle: .module)
        case .readyToTest: String(localized: "Ready for you to test", bundle: .module)
        case .connectionLost: Self.connectionLostBody
        case .done(let summary): Self.firstLine(summary) ?? String(localized: "Finished", bundle: .module)
        case .failed(let reason): Self.firstLine(reason) ?? String(localized: "Couldn't finish the request", bundle: .module)
        }
    }

    private static func firstLine(_ text: String) -> String? {
        guard let line = text.split(whereSeparator: \.isNewline).lazy
            .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return nil }
        return line.count <= maxBodyLength ? line : String(line.prefix(maxBodyLength - 1)) + "…"
    }
}
