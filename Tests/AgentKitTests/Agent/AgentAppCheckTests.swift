import Testing
import Foundation
@testable import AgentKit

@Suite struct AgentAppCheckTests {
    private func record(_ outcome: GuestLaunchRecord.Outcome) -> GuestLaunchRecord {
        GuestLaunchRecord(runtime: .stub, build: 1, outcome: outcome, redactor: NoSecrets())
    }

    @Test(arguments: [GuestLaunchRecord.Outcome.certificateMissing, .extensionMissing, .signatureRejected])
    func aMissingCertificateOrRuntimeIsUnavailable(outcome: GuestLaunchRecord.Outcome) {
        #expect(AgentAppCheck.classify(launch: record(outcome), end: .exited, stopRequestedByCheck: false) == .unavailable)
    }

    @Test func aSceneTimeoutOrSigningFailureIsALaunchFailure() {
        #expect(AgentAppCheck.classify(launch: record(.launchFailed), end: .exited, stopRequestedByCheck: false) == .launchFailed)
        #expect(AgentAppCheck.classify(launch: record(.signFailed), end: .exited, stopRequestedByCheck: false) == .launchFailed)
    }

    @Test func anExitThatTheHostReadAsACrashIsACrash() {
        #expect(AgentAppCheck.classify(launch: record(.crashed), end: .exited, stopRequestedByCheck: false) == .crashed)
    }

    @Test func theUserStoppingOrHidingTheAppIsStoppedByUser() {
        #expect(AgentAppCheck.classify(launch: record(.stopped), end: .exited, stopRequestedByCheck: false) == .stoppedByUser)
        #expect(AgentAppCheck.classify(launch: record(.launched), end: .hidden, stopRequestedByCheck: false) == .stoppedByUser)
        #expect(AgentAppCheck.classify(launch: record(.stopped), end: .hidden, stopRequestedByCheck: false) == .stoppedByUser)
        #expect(AgentAppCheck.classify(launch: record(.replaced), end: .exited, stopRequestedByCheck: false) == .stoppedByUser)
    }

    @Test func theChecksOwnStopAfterTheWindowIsHealthy() {
        #expect(AgentAppCheck.classify(launch: record(.stopped), end: .windowElapsed, stopRequestedByCheck: true) == .running)
        #expect(AgentAppCheck.classify(launch: record(.launched), end: .windowElapsed, stopRequestedByCheck: false) == .running)
    }

    @Test func aUserStopDuringTheWindowIsNotMistakenForTheChecksOwn() {
        #expect(AgentAppCheck.classify(launch: record(.stopped), end: .exited, stopRequestedByCheck: true) == .stoppedByUser)
    }

    @Test func onlyAHealthyFinalCheckWithLaunchingOnStaysOpen() {
        #expect(AgentAppCheck.shouldLeaveOpen(isFinal: true, outcome: .running, launchesAfterBuild: true))
        #expect(!AgentAppCheck.shouldLeaveOpen(isFinal: true, outcome: .running, launchesAfterBuild: false))
        #expect(!AgentAppCheck.shouldLeaveOpen(isFinal: false, outcome: .running, launchesAfterBuild: true))
        #expect(!AgentAppCheck.shouldLeaveOpen(isFinal: true, outcome: .crashed, launchesAfterBuild: true))
    }
}

/// The record never sees a certificate here, so nothing needs scrubbing.
private struct NoSecrets: SecretRedacting {
    func redact(_ text: String) -> String { text }
}
