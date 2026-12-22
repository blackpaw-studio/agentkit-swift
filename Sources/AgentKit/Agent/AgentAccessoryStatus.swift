import Foundation

/// The app-wide line for an agent request while the user is away from its project: the tab bar accessory on iOS 26
/// and a bar above the tab bar before. Only a request in flight or questions waiting get one.
public struct AgentAccessoryStatus: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case working, asking }

    public let projectID: UUID
    public let projectName: String
    public let kind: Kind
    /// "Building", "2 questions".
    public let detail: String
    private let questionCount: Int

    /// Nil while the chat is idle. Waiting questions win over a running request: they need the user.
    public init?(projectID: UUID, projectName: String, isRunning: Bool, phase: AgentRunner.Phase?, questionCount: Int) {
        if questionCount > 0 {
            kind = .asking
            detail = String(localized: "\(questionCount) questions", bundle: .module)
        } else if isRunning {
            kind = .working
            detail = AgentRunHeader.status(phase ?? .idle) ?? String(localized: "Working", bundle: .module)
        } else {
            return nil
        }
        self.projectID = projectID
        self.projectName = projectName
        self.questionCount = questionCount
    }

    public var accessibilityLabel: String {
        switch kind {
        case .working: String(localized: "\(projectName), agent \(detail.localizedLowercase)", bundle: .module, comment: "Spoken: project name, then what its agent is doing")
        case .asking: String(localized: "\(projectName), agent waiting for \(questionCount) questions", bundle: .module)
        }
    }

    /// The one to show when several projects have requests: questions first, then by project name.
    public static func prominent(_ statuses: [AgentAccessoryStatus]) -> AgentAccessoryStatus? {
        statuses.min { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .asking }
            return lhs.projectName.localizedStandardCompare(rhs.projectName) == .orderedAscending
        }
    }
}
