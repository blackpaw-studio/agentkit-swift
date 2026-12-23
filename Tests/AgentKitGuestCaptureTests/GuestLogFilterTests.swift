import AgentKitGuestCapture
import Testing

/// `osw_log_entry_kept`, the rule the guest's log hook applies to each OSLogStore entry.
@Suite struct GuestLogFilterTests {
    @Test func aGuestsOwnSubsystemIsKept() {
        // Two guest bundle IDs: a generated one and a plain one.
        #expect(osw_log_entry_kept("com.example.guest.1A2B3C", "Fixture") == 1)
        #expect(osw_log_entry_kept("fixture.todo", "Fixture") == 1)
    }

    @Test func subsystemsThatMerelyStartLikeTheHostsAreKept() {
        #expect(osw_log_entry_kept("studio.blackpaw.appwright.guest", "G") == 1)
        #expect(osw_log_entry_kept("com.kdt.livecontainer.mine", "G") == 1)
    }

    @Test func appleAndHostSubsystemsAreDropped() {
        #expect(osw_log_entry_kept("com.apple.UIKit", "UIKitCore") == 0)
        #expect(osw_log_entry_kept("studio.blackpaw.appwright", "Appwright") == 0)
        #expect(osw_log_entry_kept("com.kdt.livecontainer", "LiveContainerShared") == 0)
    }

    @Test func nslogLinesAreDroppedButOtherDefaultLogEntriesKept() {
        #expect(osw_log_entry_kept("", "Foundation") == 0)
        #expect(osw_log_entry_kept(nil, "CoreFoundation") == 0)
        #expect(osw_log_entry_kept("", "Fixture") == 1)
        #expect(osw_log_entry_kept(nil, nil) == 1)
    }
}
