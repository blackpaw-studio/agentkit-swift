#if os(macOS)   // the probe runs as a child process, and `Process` exists only there
import Foundation
import Testing

/// Crashes the probe while its other threads print or crash too, then reads what it left behind.
@Suite struct GuestCaptureFaultTests {
    /// The most a pipe holds on macOS.
    private static let pipeCapacity = 64 * 1024

    @Test func aCrashWhileOtherThreadsPrintRecordsWhatWasPrintedBeforeItAndStops() throws {
        let run = try ProbeRun("crash-while-printing")
        #expect(run.signal == SIGSEGV)
        #expect(run.crash.hasSuffix("end\n"), "\(run.crash)")
        let last = try #require(run.text("last-line.txt"))
        #expect(run.log.contains(last), "the newest line before the crash is missing")
        // Everything past the pipe's own content was printed after the crash, and there may be no end to it.
        #expect(run.log.utf8.count <= Self.pipeCapacity)
    }

    @Test(arguments: ["overflow", "overflow-on-thread-with-signal-stack"])
    func aStackOverflowIsRecordedOnAThreadWithASignalStack(mode: String) throws {
        let run = try ProbeRun(mode)
        let signal = try #require(run.signal)
        #expect(run.crash.contains("\nsignal \(signal) "), "\(run.crash)")
        #expect(run.crash.hasSuffix("end\n"), "\(run.crash)")
    }

    /// The handler has no stack to run on there, so nothing is recorded (see `osw_capture_install`).
    @Test func aStackOverflowOnAnyOtherThreadStillEndsTheProcess() throws {
        #expect(try ProbeRun("overflow-on-thread").signal != nil)
    }

    /// The handler starts on what is left of the thread's own stack and can run out of it too. The offsets go through a
    /// whole 6 KB frame, so every amount that can be left is tried.
    @Test(arguments: Array(stride(from: 0, to: 6 * 1024, by: 512)))
    func aStackOverflowThatLeavesTheHandlerTooLittleStackStillEndsTheProcess(offset: Int) throws {
        #expect(try ProbeRun("overflow-on-thread-with-large-frames-\(offset)").signal != nil)
    }

    @Test(arguments: ["crash-during-crash", "signal-during-crash", "crash-in-parallel-loop"])
    func theFirstCrashIsRecordedWholeWhenAnotherSignalFollows(mode: String) throws {
        let run = try ProbeRun(mode)
        let signal = try #require(run.signal)
        #expect(run.records.count == 1, "\(run.crash)")
        let record = try #require(run.records.first)
        #expect(record.contains("\nsignal \(signal) "), "died from \(signal): \(record)")
        #expect(record.contains("\nframes\n0"), "\(record)")
        #expect(record.hasSuffix("\nend\n"), "\(record)")
    }

    @Test func anExceptionIsRecordedWholeWhenAnotherThreadCrashes() throws {
        let run = try ProbeRun("crash-during-exception")
        let signal = try #require(run.signal)
        #expect(run.records.count == 2)
        let exception = try #require(run.records.first), crash = try #require(run.records.last)
        #expect(exception.hasPrefix("osw-crash 1\nkind exception\nname LongException\nreason rrr"))
        #expect(exception.hasSuffix("rrr\nframes\n0 probe 0x1 main + 4\nend\n"))
        #expect(crash.contains("\nsignal \(signal) "), "died from \(signal): \(crash)")
        #expect(crash.hasSuffix("\nend\n"))
    }

    @Test func outputIsLeftAloneWhenItsReaderCannotStart() throws {
        let run = try ProbeRun("no-reader")
        #expect(run.exitCode == 0)
        #expect(run.ownOutput.utf8.count == 256 * 1024)
        #expect(run.log.isEmpty)
    }
}

/// One run of the probe, ended after a limit so that a handler that never returns fails a test instead of hanging it.
private final class ProbeRun {
    private static let limitSeconds = 30.0

    /// The signal the probe died from, or nil when it exited or had to be killed.
    let signal: Int32?
    /// The probe's exit status, or nil when a signal ended it.
    let exitCode: Int32?
    /// What the probe printed where its output went before capture.
    let ownOutput: String
    let crash: String
    let log: String
    private let files: [String: String]

    init(_ mode: String) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("osw-fault-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("AgentKitGuestCaptureProbe")
        process.arguments = [dir.path, mode]
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ownOutputFile = dir.appendingPathComponent("own-output.txt")
        try Data().write(to: ownOutputFile)
        let ownOutputHandle = try FileHandle(forWritingTo: ownOutputFile)
        defer { try? ownOutputHandle.close() }
        process.standardOutput = ownOutputHandle
        process.standardError = ownOutputHandle
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        let isStuck = ended.wait(timeout: .now() + Self.limitSeconds) == .timedOut
        if isStuck {
            kill(process.processIdentifier, SIGKILL)
            ended.wait()
            Issue.record("the probe was still running after \(Int(Self.limitSeconds)) s")
        }
        signal = !isStuck && process.terminationReason == .uncaughtSignal ? process.terminationStatus : nil
        exitCode = !isStuck && process.terminationReason == .exit ? process.terminationStatus : nil
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        files = Dictionary(uniqueKeysWithValues: names.map { name in
            let data = (try? Data(contentsOf: dir.appendingPathComponent(name))) ?? Data()
            return (name, String(decoding: data, as: UTF8.self))
        })
        crash = files["crash.txt"] ?? ""
        log = files["output.log"] ?? ""
        ownOutput = files["own-output.txt"] ?? ""
    }

    /// `crash.txt` split before each record's first line.
    var records: [String] {
        crash.components(separatedBy: "osw-crash 1\n").dropFirst().map { "osw-crash 1\n" + $0 }
    }

    func text(_ name: String) -> String? { files[name] }
}
#endif
