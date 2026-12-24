import Foundation

/// Lets other work run until `condition` holds, and returns whether it did. Only a test that has already failed waits
/// for the limit.
///
/// All `@MainActor` tests take turns on one actor, so on a busy machine a single turn can last many seconds. That is why
/// the limit also needs a number of turns: the code under test always gets to run before the wait is given up.
@MainActor
func eventually(within limit: Duration = .seconds(30), _ condition: @MainActor () -> Bool) async -> Bool {
    let minimumTurns = 100
    let deadline = ContinuousClock.now + limit
    var turns = 0
    while !condition() {
        guard turns < minimumTurns || ContinuousClock.now < deadline else { return false }
        await Task.yield()
        turns += 1
    }
    return true
}
