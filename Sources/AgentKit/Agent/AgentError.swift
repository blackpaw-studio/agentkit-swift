import Foundation

public enum AgentError: Error, Equatable, Sendable {
    case unauthorized
    /// No key is saved for the provider: the user hasn't added one, as opposed to the provider refusing it.
    case missingKey
    case rateLimited(retryAfter: Double?)
    case overloaded
    /// `code` is the `URLError` code when the failure came from the URL loading system.
    case network(String, code: Int? = nil)
    case http(status: Int, body: String)
    case invalidResponse(String)
    case cancelled
}

extension AgentError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unauthorized: String(localized: "The API key was rejected.", bundle: .module)
        case .missingKey: String(localized: "No API key is saved.", bundle: .module)
        case .rateLimited: String(localized: "Rate limited by the API.", bundle: .module)
        case .overloaded: String(localized: "The API is overloaded.", bundle: .module)
        case .network(let m, _): String(localized: "Network error: \(m)", bundle: .module)
        case .http(let status, let body): "HTTP \(status): \(body)"
        case .invalidResponse(let m): String(localized: "Invalid response: \(m)", bundle: .module)
        case .cancelled: String(localized: "Cancelled.", bundle: .module)
        }
    }
}

extension AgentError {
    /// Connection failures that usually clear up on their own: a stalled or dropped link, no route, or a lookup that failed.
    static let transientNetworkCodes: Set<Int> = [
        URLError.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .dnsLookupFailed,
    ].reduce(into: []) { $0.insert($1.rawValue) }

    var isTransientNetwork: Bool {
        guard case .network(_, let code?) = self else { return false }
        return Self.transientNetworkCodes.contains(code)
    }
}
