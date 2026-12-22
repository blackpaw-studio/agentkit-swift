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
}
