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

    private struct Plain: LocalizedError {
        var errorDescription: String? { "Plain failure" }
    }

    func testModelMessageIsEnglishAllTheWayDown() {
        let error: any Error = Outer()
        XCTAssertEqual(error.message(for: .model), "Test wrapper: Test greeting")
    }

    func testUserSeesTheTranslationThroughLocalizedDescription() {
        let error: any Error = Outer()
        XCTAssertEqual(error.localizedDescription, "Enveloppe d’essai : Bonjour d’essai")
    }

    func testOtherErrorsFallBackToTheirLocalizedDescription() {
        let error: any Error = Plain()
        XCTAssertEqual(error.message(for: .model), "Plain failure")
    }
}
