import Testing
@testable import AgentKit

@Suite struct AgentReviewInputTests {
    private let small = AgentReviewInput.Caps(perFileBytes: 400, totalBytes: 1_000)

    @Test func theMessageCarriesTheIntentTheDiffAndTheFullChangedSwiftText() {
        let text = AgentReviewInput.make(
            intent: "Make the title blue",
            before: ["ContentView.swift": "Text(\"Hi\")\n", "Other.swift": "let a = 1\n"],
            after: ["ContentView.swift": "Text(\"Hi\").foregroundStyle(.blue)\n", "Other.swift": "let a = 1\n"],
            otherChanges: [], caps: small)

        #expect(text.contains("Make the title blue"))
        #expect(text.contains("-Text(\"Hi\")\n+Text(\"Hi\").foregroundStyle(.blue)"))
        #expect(text.contains("Text(\"Hi\").foregroundStyle(.blue)"))
        #expect(!text.contains("Other.swift"))  // unchanged files stay out
    }

    @Test func anAddedAndADeletedFileAreBothShown() {
        let text = AgentReviewInput.make(intent: "x", before: ["Old.swift": "old\n"], after: ["New.swift": "new\n"],
                                         otherChanges: [], caps: small)
        #expect(text.contains("+++ b/New.swift") && text.contains("--- /dev/null"))
        #expect(text.contains("--- a/Old.swift") && text.contains("+++ /dev/null"))
        // A deleted file has no current text to show.
        #expect(!text.contains("### Old.swift"))
    }

    @Test func aFileOverThePerFileCapIsListedAsOmittedInsteadOfCut() {
        let big = String(repeating: "let x = 1\n", count: 100)  // 1000 bytes
        let text = AgentReviewInput.make(intent: "x", before: ["Big.swift": ""], after: ["Big.swift": big],
                                         otherChanges: [], caps: small)
        #expect(text.contains("Not shown"))
        #expect(text.contains("Big.swift"))
        #expect(!text.contains(big))
    }

    @Test func theTotalCapOmitsLaterFilesButKeepsEarlierOnes() {
        let body = String(repeating: "a\n", count: 100)  // diff ~350 bytes + text 200: one file fits the 700 total, two do not
        let after = ["A.swift": body, "B.swift": body, "C.swift": body]
        let text = AgentReviewInput.make(intent: "x", before: [:], after: after, otherChanges: [],
                                         caps: .init(perFileBytes: 400, totalBytes: 700))
        #expect(text.contains("### A.swift"))
        #expect(text.contains("Not shown") && text.contains("C.swift"))
    }

    @Test func otherChangesAreListedByName() {
        let text = AgentReviewInput.make(intent: "x", before: ["A.swift": "a\n"], after: ["A.swift": "b\n"],
                                         otherChanges: ["Assets: logo.png", "Package added: Foo"], caps: small)
        #expect(text.contains("logo.png") && text.contains("Package added: Foo"))
    }

    @Test func writesAndDeletesOfRootFilesAreListedSinceTheDiffHoldsOnlySources() {
        let log = [AgentLogEntry(id: 0, kind: .fileWritten(name: "Info.plist", bytes: 1)),
                   AgentLogEntry(id: 1, kind: .fileWritten(name: "ContentView.swift", bytes: 1)),
                   AgentLogEntry(id: 2, kind: .fileDeleted(name: "App.entitlements")),
                   AgentLogEntry(id: 3, kind: .fileDeleted(name: "Tests/OldTests.swift"))]
        #expect(AgentReviewInput.otherChanges(in: log) == ["File written: Info.plist", "File deleted: App.entitlements"])
    }

    @Test func nonSwiftFilesGetADiffButNoFullText() {
        let text = AgentReviewInput.make(intent: "x", before: ["notes.md": "a\n"], after: ["notes.md": "b\n"],
                                         otherChanges: [], caps: small)
        #expect(text.contains("+b") && !text.contains("### notes.md"))
    }
}
