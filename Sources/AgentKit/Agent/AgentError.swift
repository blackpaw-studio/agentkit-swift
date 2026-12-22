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

extension AgentError: AudienceDescribing {
    public func description(for audience: TextAudience) -> String {
        switch self {
        case .unauthorized: LocalizedStringResource("The API key was rejected.", bundle: .module).string(for: audience)
        case .missingKey: LocalizedStringResource("No API key is saved.", bundle: .module).string(for: audience)
        case .rateLimited: LocalizedStringResource("Rate limited by the API.", bundle: .module).string(for: audience)
        case .overloaded: LocalizedStringResource("The API is overloaded.", bundle: .module).string(for: audience)
        case .network(let m, let code):
            LocalizedStringResource("Network error: \(audience == .model ? Self.english(m, code: code) : m)", bundle: .module)
                .string(for: audience)
        case .http(let status, let body): "HTTP \(status): \(body)"
        case .invalidResponse(let m): LocalizedStringResource("Invalid response: \(m)", bundle: .module).string(for: audience)
        case .cancelled: LocalizedStringResource("Cancelled.", bundle: .module).string(for: audience)
        }
    }
}

extension AgentError {
    /// The detail of a `.network` failure from the URL loading system, whose `text` is in the device's language.
    static func urlErrorDetail(_ text: String, code: Int) -> String { "\(text) (URLError \(code))" }

    /// A detail built that way, worded again in English. Any other detail is already English.
    private static func english(_ detail: String, code: Int?) -> String {
        guard let code, detail.hasSuffix(urlErrorDetail("", code: code)) else { return detail }
        return urlErrorDetail(EnglishErrorText.describe(NSError(domain: NSURLErrorDomain, code: code)), code: code)
    }

    /// Connection failures that usually clear up on their own: a stalled or dropped link, no route, or a lookup that failed.
    static let transientNetworkCodes: Set<Int> = [
        URLError.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .dnsLookupFailed,
    ].reduce(into: []) { $0.insert($1.rawValue) }

    var isTransientNetwork: Bool {
        guard case .network(_, let code?) = self else { return false }
        return Self.transientNetworkCodes.contains(code)
    }
}
