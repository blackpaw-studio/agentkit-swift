import Foundation
import Testing
@testable import AgentKitBuild

/// The callback is opened by another app, so every part of it can be missing, damaged or meant for someone else.
@Suite struct CertificateCallbackDecodingTests {
    /// Its base64 has a `+`, a `/` and padding, the characters percent-encoding changes.
    let p12 = Data([0xfb, 0xff, 0xbf, 0x00])

    func escaped(_ text: String) throws -> String {
        try #require(text.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
    }

    func parse(_ raw: String, scheme: String = "appwright") throws -> Result<ImportedCertificate, CertificateCallbackError> {
        CertificateCallback.parse(try #require(URL(string: raw)), host: .make(linkScheme: scheme))
    }

    // MARK: Values encoded twice

    /// `URL(string:)` escapes the whole string again when any of it isn't a legal URL. A store that escapes the
    /// certificate but fills in a password with a space opens exactly this.
    @Test func aCertificateEncodedTwiceIsStillRead() throws {
        let base64 = p12.base64EncodedString()
        #expect(base64.contains("+") && base64.contains("/") && base64.contains("="))
        let twice = try escaped(escaped(base64))

        #expect(try parse("appwright://certificate?cert=\(twice)&password=a%20b").get()
            == ImportedCertificate(p12: p12, password: "a b"))
    }

    /// Unlike base64, a password may contain a `%`, so a second decoding would change it.
    @Test(arguments: ["100%25", "p%41ss", "50% off", "a+b&c=d#e", "pässwörd"])
    func aPasswordIsDecodedExactlyOnce(_ password: String) throws {
        let url = try "appwright://certificate?cert=\(escaped(p12.base64EncodedString()))&password=\(escaped(password))"

        #expect(try parse(url).get().password == password)
    }

    // MARK: Missing or invalid values

    @Test(arguments: [
        ("appwright://certificate", CertificateCallbackError.missingCertificate),
        ("appwright://certificate?cert&password=x", .missingCertificate),
        ("appwright://certificate?cert=AAAA&password", .missingPassword),
        ("appwright://certificate?cert=QUI&password=x", .invalidBase64),              // no padding
        ("appwright://certificate?cert=-_-_&password=x", .invalidBase64),             // the URL-safe alphabet
        ("appwright://certificate?cert=QUJD%250A&password=x", .invalidBase64),        // a line break, encoded twice
        ("appwright://certificate?cert=QUJD%25ZZ&password=x", .invalidBase64),        // an escape that isn't one
        ("appwright://certificate?cert=%24%28BASE64%5FCERT%29&password=x", .invalidBase64), // a template left unfilled
    ])
    func aMissingOrDamagedValueIsNamed(_ raw: String, _ expected: CertificateCallbackError) throws {
        #expect(try parse(raw) == .failure(expected))
    }

    /// A p12 may have no password, and only the signer can tell; a chosen file is treated the same way.
    @Test func anEmptyPasswordIsAPassword() throws {
        #expect(try parse("appwright://certificate?cert=AAAA&password=").get().password == "")
    }

    // MARK: Someone else's link

    @Test(arguments: [
        ("https://certificate?cert=AAAA&password=x", CertificateCallbackError.wrongScheme(appName: "Sample Host")),
        ("appwright://certificate?cert=AAAA&password=x", .wrongScheme(appName: "Sample Host")),   // the default, but not this app's
        ("demo://certificates?cert=AAAA&password=x", .wrongHost),
        ("demo:certificate?cert=AAAA&password=x", .wrongHost),
        ("demo:///certificate?cert=AAAA&password=x", .wrongHost),
    ])
    func onlyTheAppsOwnCertificateLinkIsRead(_ raw: String, _ expected: CertificateCallbackError) throws {
        #expect(try parse(raw, scheme: "demo") == .failure(expected))
    }

    /// Schemes and hosts ignore case.
    @Test func theSchemeAndHostIgnoreCase() throws {
        #expect(try parse("DEMO://Certificate?cert=AAAA&password=x", scheme: "Demo").get().password == "x")
    }

    @Test func theNamesOfTheValuesIgnoreCase() throws {
        #expect(try parse("appwright://certificate?CERT=AAAA&Password=x").get().password == "x")
    }

    // MARK: What people and logs see

    @Test func everyErrorExplainsItselfInItsOwnWords() throws {
        let errors: [CertificateCallbackError] = [
            .wrongScheme(appName: "Appwright"), .wrongHost, .missingCertificate, .missingPassword, .invalidBase64, .emptyCertificate,
        ]
        let messages = try errors.map { try #require($0.errorDescription) }

        #expect(Set(messages).count == errors.count)
        for message in messages {
            #expect(message.hasSuffix("."), "the import gate adds a sentence after it")
            #expect(!message.localizedCaseInsensitiveContains("scheme"))
        }
    }

    @Test func aParsedPasswordNeverAppearsInADescription() throws {
        let password = "s3cr3t-pa55"
        let base64 = p12.base64EncodedString()
        let parsed = try parse("appwright://certificate?cert=\(escaped(base64))&password=\(password)")
        let certificate = try parsed.get()
        #expect(certificate.password == password)

        let texts = [
            certificate.description, certificate.debugDescription, "\(certificate)", "\([certificate])",
            "\(parsed)", String(describing: Optional(certificate)), "\(CertificateImportClaim.validate(certificate))",
        ]
        for text in texts {
            #expect(!text.contains(password) && !text.contains(base64))
        }
    }
}
