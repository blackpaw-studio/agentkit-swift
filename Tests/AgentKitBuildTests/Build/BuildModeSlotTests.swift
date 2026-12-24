import Testing
@testable import AgentKitBuild

@Suite struct BuildModeSlotTests {
    @Test func onlyPreviewBuildsGiveWayToForegroundBuilds() {
        #expect(BuildMode.preview(file: "A.swift", index: 0).slotKind == .preview)
        #expect(BuildMode.app.slotKind == .foreground)
        #expect(BuildMode.tests.slotKind == .foreground)
    }
}
