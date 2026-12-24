import Foundation

/// A signing certificate and its password. Its descriptions never show either.
public struct ImportedCertificate: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let p12: Data
    public let password: String

    public init(p12: Data, password: String) {
        self.p12 = p12
        self.password = password
    }

    public var description: String { "ImportedCertificate(redacted)" }
    public var debugDescription: String { description }
}

/// Why a certificate callback was refused. The messages are for people; none quotes the callback.
public enum CertificateCallbackError: Error, Equatable, Sendable, LocalizedError {
    /// The link used another scheme than the app's own.
    case wrongScheme(appName: String)
    case wrongHost, missingCertificate, missingPassword, invalidBase64, emptyCertificate

    public var errorDescription: String? {
        switch self {
        case .wrongScheme(let appName): String(localized: "The certificate link was not meant for \(appName).", bundle: .module)
        case .wrongHost: String(localized: "The link is not a certificate import.", bundle: .module)
        case .missingCertificate: String(localized: "The store did not send a certificate.", bundle: .module)
        case .missingPassword: String(localized: "The store did not send the certificate password.", bundle: .module)
        case .invalidBase64: String(localized: "The certificate the store sent is not valid base64.", bundle: .module)
        case .emptyCertificate: String(localized: "The store sent an empty certificate.", bundle: .module)
        }
    }
}

/// The certificate export of SideStore and AltStore: the URL that asks for it, and the one that brings it back.
///
/// The request carries a template of the app's own URL. Once the user agrees, the store replaces the template's two
/// placeholders with the certificate, as base64, and its password, and opens the result.
public enum CertificateCallback {
    static let host = "certificate"
    private static let certificateKey = "cert"
    private static let passwordKey = "password"

    public static func importURL(for store: SigningStore = .sideStore, host: BuildHost) -> URL {
        let template = "\(host.agentIdentity.linkScheme)://\(Self.host)?\(certificateKey)=$(BASE64_CERT)&\(passwordKey)=$(PASSWORD)"
        // Everything but letters and digits is escaped, so the template's own "&" and "=" don't end the parameter.
        guard let value = template.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "\(store.certificateScheme)://\(Self.host)?callback_template=\(value)")
        else { preconditionFailure("an escaped template always makes a URL") }
        return url
    }

    public static func parse(_ url: URL, host: BuildHost) -> Result<ImportedCertificate, CertificateCallbackError> {
        guard url.scheme?.lowercased() == host.agentIdentity.linkScheme.lowercased() else { return .failure(.wrongScheme(appName: host.agentIdentity.appName)) }
        guard url.host?.lowercased() == Self.host else { return .failure(.wrongHost) }

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let base64 = items.first(where: { $0.name.lowercased() == certificateKey })?.value else { return .failure(.missingCertificate) }
        guard let password = items.first(where: { $0.name.lowercased() == passwordKey })?.value else { return .failure(.missingPassword) }
        guard let p12 = decode(base64) else { return .failure(.invalidBase64) }
        guard !p12.isEmpty else { return .failure(.emptyCertificate) }
        return .success(ImportedCertificate(p12: p12, password: password))
    }

    /// `base64` has been unescaped once, as a query value. An escape that is still there means the value was escaped
    /// twice, which `URL(string:)` does to a callback with, say, a space in its password. Base64 has no "%", so undoing
    /// it is safe here; a password may have one, so it's left as it is.
    private static func decode(_ base64: String) -> Data? {
        base64.removingPercentEncoding.flatMap { Data(base64Encoded: $0) }
    }
}
