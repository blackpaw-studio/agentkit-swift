import Testing
@testable import AgentKit

/// One wrong tool list breaks every request, so each app runs its own policy through this check.
@Suite struct StrictToolCheckTests {
    @Test func defaultPolicyFitsEveryCombination() {
        #expect(StrictToolCheck.problems(for: .default) == [])
    }

    @Test func aPolicyThatOffersFewerToolsFits() {
        #expect(StrictToolCheck.problems(for: ToolPolicy(offered: ["read_file", "write_file", "build"], refusesUnoffered: true)) == [])
    }

    @Test func aNameTheKitDoesNotKnowIsAProblem() {
        let problems = StrictToolCheck.problems(for: ToolPolicy(offered: ["read_file", "writ_file"]))
        #expect(problems == ["writ_file is not a tool"])
    }

    @Test func theLimitIsTheProvidersTwenty() {
        #expect(StrictToolCheck.maxStrictTools == 20)
    }
}
