import Testing
import Foundation
@testable import AgentKit

@Suite struct CaseInsensitiveNamesTests {
    /// ASCII spellings, and the non-ASCII ones the comparison folds to them or confuses with each other.
    private static let pieces = ["a", "A", "e", "E", "k", "K", "s", "S", "f", "i", "I", ".", "-", "1", "01", "\u{212A}",
                                 "\u{17F}", "\u{DF}", "\u{FB01}", "\u{E9}", "\u{C9}", "e\u{301}", "\u{301}", "\u{130}",
                                 "\u{131}", "\u{1C5}", "\u{C5}", "\u{FF41}"]

    @Test func findsTheSameEarliestNameAsComparingThemAll() {
        let short = Self.pieces + Self.pieces.flatMap { first in Self.pieces.map { first + $0 } }
        // Every third short name and a few with a leading dot, where the comparison is at its strangest.
        let names = short.enumerated().filter { $0.offset % 3 == 0 }.map(\.element) + [".eK", ".a\u{1C5}", ".Ks", ".ks"]
        let index = CaseInsensitiveNames(names)
        let wrong = (short + [".\u{E9}", ".\u{C5}", ".KS"]).filter { query in
            index.firstMatch(query) != names.first { $0.caseInsensitiveCompare(query) == .orderedSame }
        }
        #expect(wrong == [])
    }
}
