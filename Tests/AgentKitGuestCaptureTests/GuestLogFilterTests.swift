import AgentKitGuestCapture
import Foundation
import Testing

/// `osw_log_entry_kept`, the rule the guest's log hook applies to each OSLogStore entry.
@Suite struct GuestLogFilterTests {
    /// The subsystems of a sample host app and of a runtime embedded in it.
    private let hostSubsystems: [String?] = ["com.example.host", "com.example.runtime"]

    private func kept(_ subsystem: String?, _ sender: String?, host: [String?]? = nil) -> Int32 {
        let copies = (host ?? hostSubsystems).map { $0.map { strdup($0) } ?? nil }
        defer { copies.forEach { free($0) } }
        let pointers: [UnsafePointer<CChar>?] = copies.map { $0.map { UnsafePointer($0) } }
        return pointers.withUnsafeBufferPointer { osw_log_entry_kept(subsystem, sender, $0.baseAddress, $0.count) }
    }

    @Test func aGuestsOwnSubsystemIsKept() {
        // Two guest bundle IDs: a generated one and a plain one.
        #expect(kept("com.example.guest.1A2B3C", "Fixture") == 1)
        #expect(kept("fixture.todo", "Fixture") == 1)
    }

    @Test func subsystemsThatMerelyStartLikeTheHostsAreKept() {
        #expect(kept("com.example.host.guest", "G") == 1)
        #expect(kept("com.example.runtime.mine", "G") == 1)
    }

    @Test func appleAndEveryListedHostSubsystemAreDropped() {
        #expect(kept("com.apple.UIKit", "UIKitCore") == 0)
        #expect(kept("com.example.host", "Host") == 0)
        #expect(kept("com.example.runtime", "Runtime") == 0)
    }

    @Test func nslogLinesAreDroppedButOtherDefaultLogEntriesKept() {
        #expect(kept("", "Foundation") == 0)
        #expect(kept(nil, "CoreFoundation") == 0)
        #expect(kept("", "Fixture") == 1)
        #expect(kept(nil, nil) == 1)
    }

    /// A NULL list, or a count of 0, names no host subsystem. The Apple and `NSLog` rules still apply.
    @Test func aMissingListDropsNoHostSubsystem() {
        #expect(osw_log_entry_kept("com.example.host", "Host", nil, 0) == 1)
        #expect(osw_log_entry_kept("com.example.host", "Host", nil, 2) == 1)
        #expect(kept("com.example.host", "Host", host: []) == 1)
        #expect(osw_log_entry_kept("com.apple.UIKit", "UIKitCore", nil, 0) == 0)
        #expect(osw_log_entry_kept(nil, "Foundation", nil, 0) == 0)
    }

    @Test func aNullEntryInTheListIsSkipped() {
        #expect(kept("com.example.host", "Host", host: [nil, "com.example.host"]) == 0)
        #expect(kept("fixture.todo", "Fixture", host: [nil]) == 1)
    }
}
