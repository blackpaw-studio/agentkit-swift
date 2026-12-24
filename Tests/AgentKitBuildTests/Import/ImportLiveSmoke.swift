import Testing
import Foundation
import AgentKit
@testable import AgentKitBuild

/// Imports a real public repo over the network, end to end (fetch, map, stage, commit). Opt-in only:
/// `LIVE_IMPORT_REPO=<owner>/<repo> swift test --filter ImportLiveSmoke`. A small SwiftUI app with an Xcode project, asset
/// catalogs, entitlements and SwiftPM pins covers the most.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_IMPORT_REPO"] != nil))
struct ImportLiveSmoke {
    static let repo = ProcessInfo.processInfo.environment["LIVE_IMPORT_REPO"] ?? ""

    @MainActor
    @Test func aPublicRepoImportsAsAProject() async throws {
        let fx = try ImportFixture(suite: "ImportLiveSmoke")
        defer { fx.cleanUp() }
        let source = GitHubRepoSource(fetch: GuardedFetch(fetcher: URLSessionAssetFetcher(), resolver: SystemHostResolver()),
                                      token: nil)
        let model = ProjectImportModel(importer: fx.importer, host: .appwright, fetchGitHub: { try await source.fetch($0, into: $1) },
                                       resolvePackages: { $0 }, isAgentBusy: { _ in false })
        model.importGitHub(Self.repo)
        await model.settle()
        guard case .finished(let project, let report) = model.phase else { Issue.record("\(model.phase)"); return }
        let origin = try #require(project.origin)
        #expect(origin.repo == Self.repo && origin.sha.count == 40)
        #expect(!project.fileOrder.isEmpty)
        #expect(project.fileOrder.allSatisfy { $0.hasSuffix(".swift") })
        #expect(try fx.store.load(project.id).fileOrder == project.fileOrder)
        #expect(fx.stagingContents().isEmpty)
        print("live import \(Self.repo)@\(origin.ref) \(origin.sha.prefix(7)): \(project.fileOrder) "
              + "report: \(report?.plainText(host: .appwright).replacingOccurrences(of: "\n", with: " | ") ?? "clean")")
    }
}
