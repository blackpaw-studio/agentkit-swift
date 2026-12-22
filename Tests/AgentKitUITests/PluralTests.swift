import Testing
@testable import AgentKitUI

// Counted sentences come from the catalog's plural variations.

@MainActor
struct PluralTests {
    @Test(arguments: [(1, "1 request"), (2, "2 requests")])
    func chatRowCountsRequests(count: Int, expected: String) {
        #expect(AgentChatList.requestCountText(count) == expected)
    }

    @Test(arguments: [(1, "1 question answered"), (2, "2 questions answered")])
    func answeredRoundsCountQuestions(count: Int, expected: String) {
        #expect(AgentAnsweredRounds.title(count: count) == expected)
    }

    @Test(arguments: [(1, "Build failed · 1 error"), (2, "Build failed · 2 errors")])
    func buildFailureCountsErrors(count: Int, expected: String) {
        #expect(AgentBuildFailedRow.title(errorCount: count) == expected)
    }

    // Line counts reach the thousands, and are printed without digit grouping.
    @Test(arguments: [(1, 0, "1 line added"), (2, 0, "2 lines added"), (1, 3, "1 line added, 3 removed"),
                      (2, 1, "2 lines added, 1 removed"), (1_200, 0, "1200 lines added"),
                      (1_200, 1_500, "1200 lines added, 1500 removed")])
    func spokenLineCounts(added: Int, removed: Int, expected: String) {
        #expect(AgentLineCounts.spokenCounts(added: added, removed: removed) == expected)
    }
}
