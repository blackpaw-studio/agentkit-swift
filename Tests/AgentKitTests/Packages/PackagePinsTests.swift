import Foundation
import Testing
@testable import AgentKit

@Suite struct PackagePinsTests {
    private let root: URL
    private let project: URL
    private let source = FakePackageSource()
    private static let commit = String(repeating: "a", count: 40), other = String(repeating: "b", count: 40)
    private static let identity = PackageIdentity(owner: "apple", repo: "swift-numerics")

    init() throws {
        root = try makeScratchDirectory()
        project = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        source.archives["1.0.0"] = Self.archive(commit: Self.commit)
        source.tagList = [PackageTag(name: "2.0.0", version: SemanticVersion(tag: "2.0.0")!, commit: nil)]
    }

    private static func archive(commit: String?) -> [UInt8] {
        FakePackageSource.archive(["Package.swift": "// swift-tools-version:5.9\n"], root: "swift-numerics-1.0.0", commit: commit)
    }

    private var store: PackageSourceStore { PackageSourceStore(root: root.appendingPathComponent("Packages")) }
    private var pins: PackagePins { PackagePins(setup: PackageSetup(source: source, store: store)) }
    private var entry: PackageSourceStore.Entry? {
        store.existingEntry(for: Self.identity, tag: PackageTag(name: "1.0.0", version: SemanticVersion(tag: "1.0.0")!, commit: nil))
    }
    private var pinned: Data? { try? Data(contentsOf: project.appendingPathComponent(PackagesResolved.fileName)) }

    private func pin(commit: String? = commit, url: String = "https://github.com/apple/swift-numerics", tag: String = "1.0.0") throws {
        try PackagesResolved(requirements: [.init(url: url, version: "from: 1.0.0")], pins: [.init(url: url, tag: tag, commit: commit)]).save(to: project)
    }

    private func emptyCaches() throws { try FileManager.default.removeItem(at: root.appendingPathComponent("Packages")) }

    private func failure() async -> PackagePinsError? {
        do { try await pins.ensureAll(in: project); return nil } catch { return error as? PackagePinsError }
    }

    @Test func aProjectWithoutPackagesAsksForNothing() async throws {
        try await pins.ensureAll(in: project)
        #expect(source.downloads.isEmpty)
    }

    /// iOS empties Caches between two builds. The release pinned is fetched, not the newest, and the list stays as it is.
    @Test func whatIOSEmptiedIsFetchedAgainAndOnlyThat() async throws {
        try pin()
        let list = pinned
        try await pins.ensureAll(in: project)
        try await pins.ensureAll(in: project)
        #expect(source.downloads == ["apple/swift-numerics@1.0.0"], "what is there isn't fetched twice")
        try emptyCaches()
        try await pins.ensureAll(in: project)
        #expect(source.downloads.count == 2 && entry?.commit == Self.commit && pinned == list)
    }

    @Test(arguments: [PackageSourceError.network("no route"), .timedOut])
    func withoutAConnectionItSaysSoInPlainWords(error: PackageSourceError) async throws {
        try pin()
        source.failure = error
        let words = try #require(await failure()?.errorDescription)
        #expect(words == "A package couldn't be downloaded. Connect to the internet, then try again.")
    }

    @Test func offlineDoesntMatterWhileTheSourcesAreThere() async throws {
        try pin()
        try await pins.ensureAll(in: project)
        source.failure = .network("no route")
        #expect(await failure() == nil)
    }

    /// Connecting wouldn't help with any of these, so the words don't send the person off to do it.
    @Test(arguments: [(PackageSourceError.rateLimited, PackagePinsError.busy), (.notFound(identity), .gone), (.tooLarge, .gone)])
    func otherFailuresHaveTheirOwnWords(error: PackageSourceError, expected: PackagePinsError) async throws {
        try pin()
        source.failure = error
        let found = await failure()
        #expect(found == expected)
    }

    /// A release can be moved to other code after it was pinned. That isn't what the version was made with.
    @Test(arguments: [other, nil])
    func aReleaseThatIsNoLongerWhatWasPinnedIsRefused(commit: String?) async throws {
        try pin()
        source.archives["1.0.0"] = Self.archive(commit: commit)
        #expect(await failure() == .gone)
        #expect(entry == nil, "a build can't find it either")
    }

    /// Another version may have left the same release from another commit in the cache.
    @Test func aCachedCopyFromAnotherCommitIsReplaced() async throws {
        try pin(commit: Self.other)
        source.archives["1.0.0"] = Self.archive(commit: Self.other)
        try await pins.ensureAll(in: project)
        try pin()
        source.archives["1.0.0"] = Self.archive(commit: Self.commit)
        try await pins.ensureAll(in: project)
        #expect(entry?.commit == Self.commit && source.downloads.count == 2)
    }

    @Test func aPinWithoutACommitTakesTheReleaseAsItIs() async throws {
        try pin(commit: nil)
        #expect(await failure() == nil && entry != nil)
    }

    @Test(arguments: [("https://evil.example/apple/swift-numerics", "1.0.0"), ("https://github.com/apple/swift-numerics", "../../1.0.0")])
    func aPinThatIsntAGitHubReleaseIsNeverFetched(url: String, tag: String) async throws {
        try pin(url: url, tag: tag)
        #expect(await failure() == .unreadableList)
        #expect(source.downloads.isEmpty)
    }

    @Test func aCancelledFetchIsACancelNotAFailure() async throws {
        try pin()
        source.failure = .cancelled
        await #expect(throws: CancellationError.self) { try await pins.ensureAll(in: project) }
    }

    // MARK: Wording

    @Test func theDefaultWordingNamesTheApp() async throws {
        try pin()
        source.failure = .rateLimited
        #expect(await failure()?.errorDescription == "A package this app uses couldn't be downloaded right now. Try again later.")
    }

    @Test func suppliedWordingIsUsedForEveryMessage() async throws {
        let wording = PackagePinsWording(thisApp: "this abacus", theApp: "the abacus")
        let worded = PackagePins(setup: PackageSetup(source: source, store: store), wording: wording)
        try pin()
        source.failure = .notFound(Self.identity)
        do { try await worded.ensureAll(in: project); Issue.record("no failure") } catch {
            #expect(error as? PackagePinsError == PackagePinsError(.gone, wording: wording))
            #expect(error.localizedDescription == "A package this abacus uses isn't available any more, so the abacus can't be built with it.")
        }
        #expect(PackagePinsError(.busy, wording: wording).errorDescription
            == "A package this abacus uses couldn't be downloaded right now. Try again later.")
        #expect(PackagePinsError(.unreadableList, wording: wording).errorDescription == "The list of packages this abacus uses can't be read.")
        #expect(PackagePinsError(.offline, wording: wording).errorDescription == PackagePinsError.offline.errorDescription)
    }
}
