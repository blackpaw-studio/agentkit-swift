import AgentKit
import Foundation
import Testing
@testable import AgentKitUI

// What the bar and menus offer for each feature set, decided without a view.

private final class FakeBuilder: AgentBuilding, @unchecked Sendable {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

@MainActor
private final class PickerHost: AgentChatHost {
    var offersList = true
    var defaultModel: AgentModel? = ModelMetadataTable.resolve(provider: .anthropic, id: "claude-opus-5-5")
    func makeModelPicker(_ mode: ModelPickerModel.Mode, current: AgentModel?) -> ModelPickerModel? {
        offersList ? ModelPickerModel(mode: mode, hasKey: { _ in true }, models: { _ in [] }, refresh: { _ in }, current: current) : nil
    }
}

@MainActor
private func makeModel(host: PickerHost) throws -> AgentChatViewModel {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Chrome-\(UUID().uuidString)"))
    let project = try store.create(name: "T")
    let backend = ScriptedBackend([])
    let chat = AgentChat(store: store, projectID: project.id, builder: FakeBuilder(), isKnownSymbol: { _ in true },
                         backend: { _ in backend })
    return AgentChatViewModel(chat: chat, host: host, store: store, projectID: project.id)
}

@MainActor @Suite struct AgentChatChromeTests {
    @Test func theMoreMenuOffersEachItemOnlyWithItsFeature() {
        #expect(AgentChatChrome.moreMenuItems(features: .all) == [.chats, .newChat, .undo])
        #expect(AgentChatChrome.moreMenuItems(features: [.modelPicker, .networkApproval, .undo]) == [.undo])
        #expect(AgentChatChrome.moreMenuItems(features: [.chatList]) == [.chats, .newChat])
        #expect(AgentChatChrome.moreMenuItems(features: []).isEmpty)
    }

    @Test func theMoreButtonShowsOnlyWhenTheMenuHasItems() {
        #expect(AgentChatChrome.showsMoreMenu(features: .all))
        #expect(AgentChatChrome.showsMoreMenu(features: [.undo]))
        #expect(AgentChatChrome.showsMoreMenu(features: [.chatList]))
        #expect(!AgentChatChrome.showsMoreMenu(features: []))
        #expect(!AgentChatChrome.showsMoreMenu(features: [.modelPicker, .networkApproval]))
    }

    @Test func theEmptyChatIntroMentionsUndoOnlyWithTheFeature() {
        #expect(AgentChatChrome.emptyIntro(features: .all).hasSuffix(" You can undo each request."))
        #expect(!AgentChatChrome.emptyIntro(features: []).contains("undo"))
        #expect(AgentChatChrome.emptyIntro(features: []).hasSuffix("fixes compile errors."))
    }

    @Test func theBadgeOpensTheModelListOnlyWhenTheFeatureTheChatAndTheHostAllowIt() {
        #expect(AgentChatChrome.badgeOpensModelList(features: .all, canPickModel: true, hasModelList: true))
        #expect(!AgentChatChrome.badgeOpensModelList(features: [.chatList], canPickModel: true, hasModelList: true))
        #expect(!AgentChatChrome.badgeOpensModelList(features: .all, canPickModel: false, hasModelList: true))
        #expect(!AgentChatChrome.badgeOpensModelList(features: .all, canPickModel: true, hasModelList: false))
    }

    @Test func theModelPickerShowsForAnEmptyChatWhoseHostHasAModelList() throws {
        let host = PickerHost()
        let model = try makeModel(host: host)
        #expect(model.showsModelPicker)

        model.features = [.chatList, .networkApproval]  // a fixed model: the badge stays, read-only
        #expect(!model.showsModelPicker)
        #expect(model.headerModel != nil)

        model.features = .all
        host.offersList = false
        #expect(!model.showsModelPicker)
    }

    @Test func aHostWithNoMembersGetsSafeDefaults() throws {
        final class Minimal: AgentChatHost {}
        let host = Minimal()
        #expect(host.defaultModel == nil && host.hasKey(for: ModelRef(provider: .anthropic, id: "x")))
        #expect(host.makeModelPicker(.chat, current: nil) == nil && host.resultLine(forRequest: 0) == nil)
        #expect(host.notices.isEmpty && host.composerNote == nil && !host.canOpenSettings && host.saveUnsavedEdits())
    }
}
