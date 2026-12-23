import Testing
import Foundation
@testable import AgentKit

@Suite struct TestsRulesMainTests {
    @Test(arguments: [
        "@main struct A {}",
        "import SwiftUI\r\n@main\r\nstruct A {}",
        "x @main",
        "é @main é",
        "// c\n@main",
        "/* a /* b */ c */ @main",
        "\"s\" @main",
        "\"a \\\" b\" @main",
        "\"\\(x)\" @main",
        // An unterminated single-line string ends at its line.
        "\"open\n@main",
        "\"\"\"\ntext \" \"\"\n\"\"\" @main",
        "#\"a \" b\\\"# @main",
        "##\"a \"# b\"## @main",
        "#\"\"\"\n\"\"\" \n\"\"\"# @main",
        "#if X\n@main",
        "### @main",
        "@main\u{2028}",
        // Interpolation isn't parsed: the inner quote closes the string.
        "\"\\(f(\"@main\"))\"",
        // A combining mark after a quote doesn't hide it.
        "\"\u{301}a\" @main",
    ])
    func findsAnAttributeInCode(source: String) {
        #expect(TestsRules.declaresMain(source))
    }

    @Test(arguments: [
        "",
        "@mai",
        "// @main",
        // Only LF ends a line comment.
        "// c\r@main",
        "/* @main */",
        "/* /* */ @main */",
        "/* unterminated /* @main",
        "/*/ @main",
        "\"@main\"",
        "\"a \\\" @main\"",
        "\"\"\"\n@main\n\"\"\"",
        "\"\"\" unterminated\n@main",
        "#\"@main\"#",
        "##\"a \"# @main\"##",
        "#\"\"\"\n\"\"\" @main\n\"\"\"#",
        "#\"unterminated @main",
        // Identifier characters on either side, including combining marks and non-ASCII letters and digits.
        "@mainly",
        "@main_",
        "@main1",
        "@mainé",
        "@main\u{301}",
        "@main٣",
        "a@main",
        "é@main",
        "e\u{301}@main",
        "_@main",
        "𝒳@main",
        "@main𝒳",
        // An unterminated raw string also skips as many characters past the line end as its closer is long.
        "##\"a\né@main",
    ])
    func ignoresEverythingElse(source: String) {
        #expect(!TestsRules.declaresMain(source))
    }

    /// Rebuilding the closer at every position made this take time proportional to hashes times length.
    @Test func aRawStringOpenedWithManyHashesIsScannedQuickly() {
        let source = String(repeating: "#", count: 40_000) + "\"" + String(repeating: "a", count: 40_000)
        let elapsed = ContinuousClock().measure { #expect(!TestsRules.declaresMain(source)) }
        #expect(elapsed < .seconds(5))
    }
}
