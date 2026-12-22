import AgentKit
import XCTest

/// The test catalog (`Resources/Localizable.xcstrings`) translates these keys into French. A resource pinned to `fr`
/// stands in for a French device, whatever language the machine running the tests uses.
private func french(_ key: String.LocalizationValue) -> LocalizedStringResource {
    LocalizedStringResource(key, locale: Locale(identifier: "fr"), bundle: .atURL(Bundle.module.bundleURL))
}

final class TextAudienceTests: XCTestCase {
    private var greeting: LocalizedStringResource { french("Test greeting") }

    private func files(_ count: Int) -> LocalizedStringResource { french("\(count) test files") }

    func testUserTextIsTranslated() {
        XCTAssertEqual(greeting.string(for: .user), "Bonjour d’essai")
    }

    func testModelTextStaysEnglishWhenTheKeyHasAnotherTranslation() {
        XCTAssertEqual(greeting.string(for: .model), "Test greeting")
    }

    func testModelPluralsFollowEnglishRules() {
        XCTAssertEqual(files(1).string(for: .model), "1 test file")
        XCTAssertEqual(files(2).string(for: .model), "2 test files")
    }
}

/// `description(for:)`, `errorDescription` and `message(for:)` across a nested pair of errors.
final class AudienceDescribingTests: XCTestCase {
    private struct Inner: AudienceDescribing {
        func description(for audience: TextAudience) -> String { french("Test greeting").string(for: audience) }
    }

    private struct Outer: AudienceDescribing {
        func description(for audience: TextAudience) -> String {
            french("Test wrapper: \(Inner().message(for: audience))").string(for: audience)
        }
    }

    func testModelMessageIsEnglishAllTheWayDown() {
        let error: any Error = Outer()
        XCTAssertEqual(error.message(for: .model), "Test wrapper: Test greeting")
    }

    func testUserSeesTheTranslationThroughLocalizedDescription() {
        let error: any Error = Outer()
        XCTAssertEqual(error.localizedDescription, "Enveloppe d’essai : Bonjour d’essai")
    }

    /// The error a device in Chinese gets for a refused connection.
    func testASystemErrorIsEnglishForTheModelWhateverTheDeviceSpeaks() {
        let error: any Error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost,
                                       userInfo: [NSLocalizedDescriptionKey: "无法连接服务器。"])
        XCTAssertEqual(error.message(for: .model), "Could not connect to the server.")
        XCTAssertEqual(error.message(for: .user), "无法连接服务器。")
    }
}
