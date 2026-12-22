import AgentActivityModel
import Foundation
import Testing
@testable import AgentKit

/// Stands in for a translated device: text rendered for the user comes back wrapped, text for the model does not.
private func translated<T>(_ body: () throws -> T) rethrows -> T {
    try TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }, operation: body)
}

private func translated<T>(_ body: () async throws -> T) async rethrows -> T {
    try await TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }, operation: body)
}

@Suite struct CatalogPluralTests {
    @Test(arguments: [(1, "1 question"), (2, "2 questions")])
    func waitingQuestions(count: Int, expected: String) {
        let status = AgentAccessoryStatus(projectID: UUID(), projectName: "Tides", isRunning: false, phase: nil,
                                          questionCount: count)
        #expect(status?.detail == expected)
        #expect(status?.accessibilityLabel == "Tides, agent waiting for \(expected)")
    }

    @Test(arguments: [(1, "1 question needs your answer"), (2, "2 questions need your answer")])
    func questionNotification(count: Int, expected: String) {
        let policy = AgentNotificationPolicy(projectID: UUID(), projectName: "Tides")
        #expect(policy.decide(.question(count: count), appIsForeground: false)?.body == expected)
    }

    @Test(arguments: [(1, "1 question for you", "Rebuilding after fixing 1 error"),
                      (2, "2 questions for you", "Rebuilding after fixing 2 errors")])
    func liveActivityLines(count: Int, asking: String, rebuilding: String) {
        func line(_ phase: AgentRunner.Phase, _ kind: AgentLogEntry.Kind) -> String {
            AgentActivityMapping.state(runnerPhase: phase, turns: 1, caps: .init(), lastBuild: nil, pause: nil,
                                       log: [AgentLogEntry(id: 0, kind: kind)]).line
        }
        #expect(line(.asking(AgentQuestionBatch(toolUseID: "q", questions: [])), .askedQuestions(count: count)) == asking)
        #expect(line(.building, .build(succeeded: false, errorCount: count, errors: nil)) == rebuilding)
    }

    @Test(arguments: [(1, "1 model"), (2, "2 models")])
    func models(count: Int, expected: String) {
        #expect(RowStatus.models(count) == expected)
        #expect(RowStatus.provider(.offline(count: count, fetchedAt: .distantPast, reason: "")).text == "\(expected), offline")
    }

    @Test(arguments: [(1, "1 byte"), (2, "2 bytes")])
    func bytes(count: Int, expected: String) {
        #expect(AgentFormat.bytes(count) == expected)
    }

    @Test(arguments: [(1, "Asked 1 question", "1 error", "1 result"), (2, "Asked 2 questions", "2 errors", "2 results")])
    func logRows(count: Int, asked: String, errors: String, results: String) {
        let rows = AgentLogPresentation.rows(from: [
            AgentLogEntry(id: 0, kind: .askedQuestions(count: count)),
            AgentLogEntry(id: 1, kind: .build(succeeded: false, errorCount: count, errors: nil)),
            AgentLogEntry(id: 2, kind: .searchedWeb(query: "q", results: count)),
        ], phase: .idle)
        #expect(rows.map(\.title).first == asked)
        #expect(rows[1].detail == errors)
        #expect(rows[2].detail == results)
    }

    @Test(arguments: [(1, "1 turn · 1 build · 5s"), (2, "2 turns · 2 builds · 5s")])
    func requestDigest(count: Int, expected: String) {
        let log = (0..<count).flatMap { index in
            [AgentLogEntry(id: index * 2, kind: .turnUsage(turn: index, usage: TokenUsage(), costUSD: nil)),
             AgentLogEntry(id: index * 2 + 1, kind: .build(succeeded: true, errorCount: 0, errors: nil))]
        }
        #expect(AgentRequestDigest(log: log, wallTimeSeconds: 5, costUSD: nil, filesChanged: []).stats == expected)
    }

    @Test(arguments: [(1, "Skipped 1 step"), (2, "Skipped 2 steps")])
    func skippedSteps(count: Int, expected: String) {
        let lines = Array(repeating: AgentStepLine(step: .back, status: .notRun), count: count)
        #expect(AgentStepFeed.lines(lines).last?.text == expected)
    }

    @Test(arguments: [(0.0101, "Cost so far: 1 cent"), (0.02, "Cost so far: 2 cents"), (1.01, "Cost so far: 1 dollar 1 cent"),
                      (2.02, "Cost so far: 2 dollars 2 cents")])
    func spokenCost(usd: Double, expected: String) {
        #expect(ChatCostTotal(thread: nil, live: .init(knownUSD: usd, isUnknown: false)).spokenCost == expected)
    }

    @Test func liveLineCounts() {
        #expect(LiveWriteChange(added: 1, removed: nil).label == "+1 line")
        #expect(LiveWriteChange(added: 2, removed: nil).label == "+2 lines")
        #expect(LiveWriteChange(added: 1_200, removed: nil).label == "+1200 lines")
        #expect(LiveWriteChange(added: 1, removed: 1_200).label == "+1 −1200 lines")
    }
}

/// Errors and labels read by both: the user gets the translation, the model the English it has always had.
@Suite struct AudienceSplitTests {
    private func expectSplit(_ error: () -> any Error, model: String,
                             sourceLocation: SourceLocation = #_sourceLocation) {
        translated {
            let error = error()
            #expect(error.message(for: .model) == model, sourceLocation: sourceLocation)
            #expect(error.localizedDescription == "⟦\(model)⟧", sourceLocation: sourceLocation)
        }
    }

    @Test func projectStoreAndAssets() {
        expectSplit({ ProjectStoreError.fileNotFound("A.swift") }, model: "No file named “A.swift”.")
        expectSplit({ ProjectAssetError.notFound("a.png") }, model: "No asset named a.png.")
        expectSplit({ ProjectAttachmentError.notFound("a.png") }, model: "No attachment named a.png.")
    }

    @Test func notesByteCountsAreNotGrouped() {
        expectSplit({ ProjectNotes.Error.tooLarge(bytes: 5_000) },
                    model: "The notes are 5000 bytes; the limit is 4096. Send shorter notes: keep only what is durable.")
    }

    @Test func buildSettings() {
        expectSplit({ BuildSettingError.tooManyFlags(32) }, model: "A project can have at most 32 custom flags.")
        translated {
            #expect(BuildSettings.Key.optimization.title(for: .model) == "Optimization")
            #expect(BuildSettings.Key.optimization.title == "⟦Optimization⟧")
            #expect(BuildSettings.default.valueDescription(for: .customFlags, audience: .model) == "none")
            #expect(BuildSettings.default.valueDescription(for: .customFlags) == "⟦none⟧")
        }
    }

    @Test func toolInput() {
        translated {
            guard case .failure(let error) = AssetName.validate("App.swift.png", existingAssets: [], swiftFiles: ["app.swift.png"])
            else { Issue.record("expected a failure"); return }
            #expect(error.message == "\"App.swift.png\" clashes with a Swift file of the same name.")
            #expect(error.userMessage == "⟦\(error.message)⟧")
        }
    }

    @Test func packageSource() {
        expectSplit({ PackageSourceError.rateLimited },
                    model: "GitHub's anonymous rate limit was hit (60 requests an hour). Try again later.")
        expectSplit({ PackageManagerError.describing(PackageSourceError.timedOut) }, model: "GitHub took too long to answer.")
        expectSplit({ PackagesResolvedError.newerVersion(9) },
                    model: "Packages.resolved is from a newer Appwright (format 9).")
        expectSplit({ PackageArchiveError.truncated }, model: "The package archive is cut short.")
        expectSplit({ PackageManifestError.unreadable("bad import") },
                    model: "Can't read this package's Package.swift (bad import).")
    }

    @Test func rejectedTargetsTranslateTheirReasonToo() {
        translated {
            let error = TargetRejection(target: "Kit", reason: "it uses unsafeFlags")
            #expect(error.message(for: .model) == "Kit can't be built: it uses unsafeFlags.")
            #expect(error.message == "⟦Kit can't be built: ⟦it uses unsafeFlags⟧.⟧")
        }
    }

    @Test func buildErrors() {
        expectSplit({ PackageBuildStepError.noSources }, model: "The project has no .swift files to build.")
        expectSplit({ PackagePinsError.offline },
                    model: "A package couldn't be downloaded. Connect to the internet, then try again.")
        expectSplit({ PackagePinsError.busy },
                    model: "A package this app uses couldn't be downloaded right now. Try again later.")
        expectSplit({ PackageBuildPlanError.cycle(["a/A", "b/B"]) },
                    model: "Packages depend on each other in a cycle (a/A → b/B).")
    }

    @Test func checkpointTitles() {
        let checkpoint = Checkpoint(id: 1, meta: CheckpointMeta(date: .distantPast, kind: .agent, label: ""))
        let restored = Checkpoint(id: 2, meta: CheckpointMeta(date: .distantPast, kind: .beforeRestore,
                                                             label: "Before restoring 'Mine'"))
        translated {
            #expect(checkpoint.title == "⟦Before an agent request⟧")
            #expect(checkpoint.title(for: .model) == "Before an agent request")
            #expect(restored.title == "⟦Before restoring 'Mine'⟧")
            #expect(restored.title(for: .model) == "Before restoring 'Mine'")
        }
    }
}

private struct NoBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

/// The tool results the model reads, produced while the device is in another language.
@Suite struct ToolResultLanguageTests {
    private func makeExecutor(packages: (any AgentPackageManaging)? = nil) throws -> ProjectToolExecutor {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("L10n-\(UUID().uuidString)"))
        let project = try store.create(name: "L")
        return ProjectToolExecutor(store: store, projectID: project.id, builder: NoBuilder(), isKnownSymbol: { _ in true },
                                   packages: packages)
    }

    @Test func caughtStoreErrorsStayEnglish() async throws {
        let executor = try makeExecutor()
        let out = await translated { await executor.run(.updateNotes(String(repeating: "a", count: 5_000))) }
        #expect(out.text == "The notes are 5000 bytes; the limit is 4096. Send shorter notes: keep only what is durable.")
    }

    @Test func rejectedBuildSettingsStayEnglish() async throws {
        let executor = try makeExecutor()
        let out = await translated { await executor.run(.setBuildSetting(.optimization, "fast")) }
        #expect(out.text == "“fast” isn't a valid value for optimization. Use debug or release.")
    }

    @Test func changedBuildSettingsStayEnglish() async throws {
        let executor = try makeExecutor()
        let out = await translated { await executor.run(.setBuildSetting(.optimization, "release")) }
        #expect(out.text == "Optimization is now release. The next build uses it.")
    }

    @Test func packageFailuresStayEnglish() async throws {
        let fake = FakePackages()
        let executor = try makeExecutor(packages: fake)
        let out = await translated {
            fake.removeFailure = PackageManagerError.describing(PackageSourceError.timedOut)
            return await executor.run(.removePackage(name: "Kit"))
        }
        #expect(out.text == "GitHub took too long to answer.")
    }

    @Test(arguments: [
        (AgentTools.updateNotesName, ["contents": String(repeating: "a", count: 5_000)],
         "The notes are 5000 bytes; the limit is 4096. Send shorter notes: keep only what is durable."),
        (AgentTools.setBuildSettingName, ["key": "optimization", "value": "fast"],
         "“fast” isn't a valid value for optimization. Use debug or release."),
    ])
    func refusedToolInputStaysEnglish(name: String, strings: [String: String], expected: String) {
        let input = JSONValue.object(strings.map { JSONValue.Member(key: $0.key, value: .string($0.value)) })
        translated {
            guard case .failure(let error) = ToolValidator.validate(name: name, input: input) else {
                Issue.record("expected a refusal"); return
            }
            #expect(error.message == expected)
        }
    }
}
