import Foundation
import Testing
@testable import AgentKit

// The model and the run files read English even on a device whose Foundation speaks another language. Foundation
// can't be switched to one inside a test, so these errors carry the translated text where URLSession and Foundation
// put it: `NSLocalizedDescriptionKey`, which `localizedDescription` returns as is.

private let translated = "无法连接服务器。"

private func foreign(_ domain: String, _ code: Int, _ info: [String: Any] = [:]) -> any Error {
    NSError(domain: domain, code: code, userInfo: info.merging([NSLocalizedDescriptionKey: translated]) { given, _ in given })
}

/// Marks everything read from the catalog for the user, standing in for a translation.
private func translating<T>(_ body: () throws -> T) rethrows -> T {
    try TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }, operation: body)
}

@Suite struct EnglishErrorTextTests {
    @Test(arguments: [
        (NSURLErrorDomain, NSURLErrorNotConnectedToInternet, "The Internet connection appears to be offline."),
        (NSURLErrorDomain, NSURLErrorTimedOut, "The request timed out."),
        (NSURLErrorDomain, NSURLErrorCannotFindHost, "A server with the specified hostname could not be found."),
        (NSURLErrorDomain, NSURLErrorCannotConnectToHost, "Could not connect to the server."),
        (NSURLErrorDomain, NSURLErrorNetworkConnectionLost, "The network connection was lost."),
        (NSURLErrorDomain, NSURLErrorCancelled, "cancelled"),
        (NSURLErrorDomain, NSURLErrorSecureConnectionFailed, "A TLS error caused the secure connection to fail."),
        (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted, "The certificate for this server is invalid."),
        (NSCocoaErrorDomain, NSFileReadNoSuchFileError, "The file couldn’t be opened because it doesn’t exist."),
        (NSCocoaErrorDomain, NSFileReadNoPermissionError,
         "The file couldn’t be opened because you don’t have permission to view it."),
        (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError, "The file couldn’t be saved because there isn’t enough space."),
        (NSCocoaErrorDomain, NSFileWriteFileExistsError,
         "The file couldn’t be saved because a file with the same name already exists."),
        (NSCocoaErrorDomain, NSFileReadCorruptFileError,
         "The file couldn’t be opened because it isn’t in the correct format."),
        (NSCocoaErrorDomain, NSPropertyListReadCorruptError, "The data couldn’t be read because it isn’t in the correct format."),
        (NSPOSIXErrorDomain, Int(ECONNREFUSED), "Connection refused"),
        (NSPOSIXErrorDomain, Int(ENOSPC), "No space left on device"),
        ("kCFErrorDomainCFNetwork", NSURLErrorTimedOut, "The request timed out."),
        ("Acme.Failure", 7, translated),
    ])
    func commonFailuresAreEnglishForTheModel(domain: String, code: Int, english: String) {
        #expect(foreign(domain, code).message(for: .model) == english)
        #expect(foreign(domain, code).message(for: .user) == translated)
    }

    @Test func aFileErrorNamesItsFile() {
        let error = foreign(NSCocoaErrorDomain, NSFileReadNoSuchFileError, [NSFilePathErrorKey: "/tmp/a/notes.md"])
        #expect(error.message(for: .model) == "The file “notes.md” couldn’t be opened because there is no such file.")
    }

    @Test func anUnknownCodeIsNamedByDomainAndCode() {
        #expect(foreign(NSURLErrorDomain, -4242).message(for: .model) == "NSURLErrorDomain error -4242")
    }

    @Test func theUnderlyingErrorFollowsUnlessItSaysTheSame() {
        let posix = foreign(NSPOSIXErrorDomain, Int(ECONNREFUSED))
        let network = foreign("kCFErrorDomainCFNetwork", NSURLErrorCannotConnectToHost, [NSUnderlyingErrorKey: posix])
        let error = foreign(NSURLErrorDomain, NSURLErrorCannotConnectToHost, [NSUnderlyingErrorKey: network])
        #expect(error.message(for: .model) == "Could not connect to the server. (Connection refused)")
    }

    @Test func anErrorsOwnWordsAreKept() {
        struct Worded: LocalizedError { var errorDescription: String? { "Signing failed." } }
        #expect(Worded().message(for: .model) == "Signing failed.")
    }

    /// AgentKit's own errors, which the user reads translated, have English for the model and the run files.
    @Test(arguments: [
        (AgentError.missingKey, "No API key is saved."),
        (AgentError.overloaded, "The API is overloaded."),
        (AgentError.network("no route"), "Network error: no route"),
        (AgentError.invalidResponse("x"), "Invalid response: x"),
        (AgentSnapshotError.notFound(3), "That checkpoint is no longer there."),
        (AgentChatError.busy, "The agent is already working on a request."),
        (AgentChatArchiveError.unknownChat, "That chat is no longer in the list."),
        (AgentThreadError.unsupportedSchema(9),
         "This chat was saved by a newer version of the app. Start a new chat; your project files aren't affected."),
        (AgentReviewError.incomplete, "The review ended without a result. Try again."),
        (PreviewSnapshotError.fileMissing("A.swift"), "A.swift isn't in this project."),
    ] as [(any Error, String)])
    func agentKitErrorsSplitByAudience(error: any Error, english: String) {
        translating {
            #expect(error.message(for: .model) == english)
            #expect(error.localizedDescription == "⟦\(english)⟧")
        }
    }
}

private struct TranslatedSource: PackageSource {
    func tags(of identity: PackageIdentity) async throws -> [PackageTag] { [] }
    func archive(of identity: PackageIdentity, tag: PackageTag, to file: URL) async throws {
        throw foreign(NSURLErrorDomain, NSURLErrorTimedOut)
    }
}

/// The places that turn a system error into text of their own.
@Suite struct SystemErrorTextSiteTests {
    private let resolver = FakeResolver(table: ["example.com": [publicPeer]])
    private let url = URL(string: "https://example.com/a")!
    private let unreachable = ScriptedFetcher { _ in throw foreign(NSURLErrorDomain, NSURLErrorCannotConnectToHost) }

    @Test func aPageThatCantBeReachedIsReportedInEnglish() async {
        let result = await WebPageFetcher(fetcher: unreachable, resolver: resolver).fetch(url)
        guard case .failure(let error) = result else { Issue.record("got \(result)"); return }
        #expect(error == .transport("Could not connect to the server."))
    }

    @Test func aGuardedFetchThatCantConnectReportsEnglish() async {
        await #expect(throws: GuardedFetchError.transport("Could not connect to the server.")) {
            _ = try await GuardedFetch(fetcher: unreachable, resolver: resolver).data(url, maxBytes: 10)
        }
    }

    @Test func aDownloadFailureInThePackagePinsIsEnglishForTheModel() async throws {
        let root = try makeScratchDirectory()
        let url = "https://github.com/apple/swift-numerics"
        try PackagesResolved(requirements: [.init(url: url, version: "from: 1.0.0")],
                             pins: [.init(url: url, tag: "1.0.0", commit: nil)]).save(to: root)
        let pins = PackagePins(setup: PackageSetup(source: TranslatedSource(),
                                                   store: PackageSourceStore(root: root.appendingPathComponent("Packages"))))
        do {
            try await pins.ensureAll(in: root)
            Issue.record("expected a failure")
        } catch {
            #expect(error.message(for: .model) == "The request timed out.")
        }
    }

    @Test func aPackageFailureKeepsBothLanguages() {
        let error = PackageManagerError.describing(foreign(NSURLErrorDomain, NSURLErrorTimedOut))
        #expect(error.message == translated)
        #expect(error.message(for: .model) == "The request timed out.")
    }

    private var backend: BackendFailures { BackendFailures(apiKey: "k", unauthorizedStatuses: [401], overloadedStatuses: [529]) }

    @Test func aProviderConnectionFailureIsEnglishForTheModel() {
        let url = backend.mapped(URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: translated]))
        #expect(url.localizedDescription == "Network error: \(translated) (URLError -1004)")
        #expect(url.message(for: .model) == "Network error: Could not connect to the server. (URLError -1004)")
        let other = backend.mapped(foreign(NSPOSIXErrorDomain, Int(ECONNREFUSED)))
        #expect(other.message(for: .model) == "Network error: Connection refused")
    }

    @Test func theBackgroundLogDescribesAnErrorInEnglish() {
        let line = BackgroundDiagnostics.describe(foreign(NSPOSIXErrorDomain, Int(EPERM)))
        #expect(line == "NSPOSIXErrorDomain 1: Operation not permitted")
    }
}
