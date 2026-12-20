import AgentKit
import Foundation
import Observation

/// The agent chat of one project as the UI sees it: wraps the host's `AgentChat` (thread, snapshots, undo) with the UI's
/// side: the composer and its draft, streaming text, errors, steering, reviews and the chat list.
///
/// The host builds the `AgentChat` (its tool policy, builder, store) and keeps what is its own (launching the build,
/// the editor, background work) behind `AgentChatHost`. The view model never constructs or configures either.
///
/// # Using it
/// - Create one per chat, hold it for as long as the chat should live (closing the view keeps the draft and a running
///   request), and give it to `AgentChatView`. The host is held weakly: keep it alive as long as the model.
/// - Forward the chat's `onDelta` to `receive(_:)`, so streaming text reaches the transcript.
/// - **Actions** return at once and none is tied to a view's lifetime: `send()`, `answer(_:)`, `cancel()` (the only
///   way a request stops, besides finishing), `undo()`, `newChat()`, `reopen(_:)`, `deleteChat(_:)`, `renameChat(_:_:)`.
///   Tests and hosts can `await waitForRequest()` to see one through.
/// - **Lifetime:** a request or review in flight holds the model only weakly. Dropping the last reference (a host
///   closing its overlay, say) cancels it, even while it waits on a question, and the host still gets `requestDidFinish`.
///   Keep the model for as long as the chat should keep running.
/// - The key is never stored here: `AgentChatHost.hasKey(for:)` is asked before every request.
@MainActor @Observable
public final class AgentChatViewModel {
    public typealias PendingRequest = AgentChatPendingRequest

    public struct ChatEntry: Identifiable, Equatable, Sendable {
        public let meta: AgentChatMeta
        public let isCurrent: Bool
        public var id: UUID { meta.id }
    }

    public let chat: AgentChat
    @ObservationIgnored public private(set) weak var host: (any AgentChatHost)?
    @ObservationIgnored let store: ProjectStore
    @ObservationIgnored let projectID: UUID
    @ObservationIgnored let caps: AgentRunner.Caps
    @ObservationIgnored let titleGenerator: ChatTitleGenerator
    /// Where this chat's screenshots are stored, for the transcript's thumbnails. Nil where there are none.
    @ObservationIgnored public let screenshotStore: (any ScreenshotStore)?

    /// Parts of the chat the host switched off. The view sets it from its `features` argument. Switching
    /// `.networkApproval` off while an approval is pending denies it, however this is set.
    public var features: AgentChatFeatures = .all {
        didSet { if features != oldValue { denyHiddenApproval() } }
    }
    /// Which screen is in front (see `AgentChatRoute`).
    public var route: AgentChatRoute = .transcript
    /// Screenshot and scenario switches; all off by default.
    public var debugOptions = AgentChatDebugOptions()

    /// Files handed to this chat from outside it (a run bar's screenshot), waiting for the composer to take them.
    public let incoming = IncomingAttachments()
    /// The unsent message (text and chips). It lives here, not in the view, so closing the chat keeps it. `newChat()`
    /// and a send clear it; it isn't saved across a relaunch.
    public let composer: AttachmentComposer
    /// Each chat's own unsent message: switching chats parks this one and brings back the other's.
    @ObservationIgnored public private(set) lazy var drafts = ChatDraftStore(live: composer.store)
    public var draftText: String {
        get { composer.store.text }
        set { composer.store.text = newValue }
    }

    public internal(set) var stream = AgentStreamText()
    /// A request is in flight, from the moment `send` accepts it until its run files are written.
    public internal(set) var isRunning = false
    /// The request a fresh-context review is running for. A review and a request never run together.
    public internal(set) var reviewingIndex: Int?
    /// Why a request's last review failed, by request index; cleared when it is tried again.
    public internal(set) var reviewErrors: [Int: String] = [:]
    @ObservationIgnored nonisolated(unsafe) var reviewTask: Task<Void, Never>?
    /// Turns whose request has ended but whose closing build launch or follow-up request hasn't settled.
    public internal(set) var isWrappingUp = false
    @ObservationIgnored var turnsWrappingUp = 0 { didSet { isWrappingUp = turnsWrappingUp > 0 } }
    /// No key for the next request. The host's key UI clears it when it goes away.
    public var needsKey = false
    /// What the user has chosen or typed for the pending questions. It lives here so closing the view keeps it.
    public var answerDraft = AgentAnswerDraft(questions: [])
    /// Set when the saved thread can't be used. Cleared by `newChat()`.
    public internal(set) var unusableReason: String?
    /// The technical reason behind `unusableReason`, for Copy Details; never shown as the message.
    public internal(set) var unusableDetail: String?
    public var lastError: String?
    /// The request in flight, from `send` until its summary is in the thread.
    public internal(set) var pending: AgentChatPendingRequest?
    /// Set by a successful Undo and cleared by the next request: the latest outcome no longer describes the files.
    public internal(set) var didUndo = false
    /// Steering text a request ended without delivering, for the composer to take (`takeReturnedDraft`).
    public var returnedDraft: String?
    /// The archived chats, newest first. Refreshed after every chat operation and title.
    public internal(set) var archivedChats: [AgentChatMeta] = []

    // Request bookkeeping, kept for the extensions.
    /// Cancelling a task is thread-safe, which is all `deinit` does with these two.
    @ObservationIgnored nonisolated(unsafe) var sendTask: Task<Void, Never>?
    @ObservationIgnored var flushedCount = 0
    /// The finished runner of the previous request, so its log isn't mistaken for the new one's.
    @ObservationIgnored weak var previousRunner: AgentRunner?
    @ObservationIgnored var isTrackingLog = false
    @ObservationIgnored var isTrackingAsk = false
    /// Identifies the request in flight, so an observation registered for an earlier one does nothing.
    @ObservationIgnored var requestToken = UUID()
    @ObservationIgnored var titling: Set<UUID> = []
    @ObservationIgnored var liveBaselineCache: (name: String, contents: String?)?

    /// - Parameters:
    ///   - host: held weakly.
    ///   - store, projectID: where the project's files and attachments live (what the chat was built on).
    ///   - caps: the same caps the chat was built with, for the outcome text.
    ///   - titleGenerator: titles a chat after its first request; the default uses the prompt's first line.
    ///   - screenshotStore: resolves the chat's screenshot references for the transcript.
    ///   - composer: the composer to start from (the default is empty).
    public init(chat: AgentChat, host: any AgentChatHost, store: ProjectStore, projectID: UUID,
                caps: AgentRunner.Caps = .init(), titleGenerator: ChatTitleGenerator = ChatTitleGenerator(model: nil),
                screenshotStore: (any ScreenshotStore)? = nil, composer: AttachmentComposer = AttachmentComposer()) {
        self.screenshotStore = screenshotStore
        self.chat = chat
        self.host = host
        self.store = store
        self.projectID = projectID
        self.caps = caps
        self.titleGenerator = titleGenerator
        self.composer = composer
    }

    /// A request that goes away with the model must not stay suspended on a question.
    deinit {
        sendTask?.cancel()
        reviewTask?.cancel()
    }

    // MARK: Derived state

    public var isReviewing: Bool { reviewingIndex != nil }
    /// A request runs or a review does.
    public var isBusy: Bool { isRunning || isReviewing }
    /// The questions the agent is waiting on, including one restored from the saved thread after a relaunch. A network
    /// approval is hidden (and denied) while `features` lacks `.networkApproval`.
    public var pendingAsk: AgentQuestionBatch? {
        guard let batch = chat.pendingAsk else { return nil }
        return batch.approval != nil && !features.contains(.networkApproval) ? nil : batch
    }
    /// A request a relaunch found cut short, which Continue picks up.
    public var interrupted: AgentInterruptedRequest? { chat.interrupted }
    /// What a chat reloaded mid-request waits for besides answers: the app open on screen, to run the app.
    public var pendingPause: AgentPause? { chat.pendingPause }
    /// The request in flight, or the one paused on a question after a relaunch.
    public var activeRequest: AgentChatPendingRequest? {
        pending ?? chat.thread?.pendingRequest.map { AgentChatPendingRequest(index: $0.index, prompt: $0.prompt) }
    }
    public var outcomeSummary: AgentOutcomeSummary? {
        chat.currentRunner?.outcome.map { AgentOutcomeSummary($0, caps: caps) }
    }
    /// What the transcript shows as the user's turns (see `AgentChatUserTurn`).
    public var userTurns: [AgentChatUserTurn] {
        AgentChatUserTurn.turns(in: chat.thread, active: activeRequest, interrupted: chat.interrupted)
    }
    /// The runner of the request in flight or just finished, unless it is the previous request's.
    public var activeRunner: AgentRunner? {
        guard let runner = chat.currentRunner, runner !== previousRunner else { return nil }
        return runner
    }
    /// The chat's progress is paused on the user: questions, a paused run, or an interrupted request.
    public var isAwaitingUser: Bool { pendingAsk != nil || pendingPause != nil }

    // MARK: Models and keys

    /// The model the next request runs on, so the key check and the request agree.
    var nextModel: ModelRef? { chat.nextRequestModel(selected: host?.defaultModel) }
    public var nextProvider: ModelProvider? { nextModel?.provider }
    /// Whether that provider can be used now.
    public var hasKeyForNextRequest: Bool { nextModel.map { host?.hasKey(for: $0) ?? true } ?? false }
    /// The chat's own model (a held pick before its thread exists), else the host's default, as a model.
    public var headerModel: AgentModel? { nextModel.map { host?.resolveModel($0) ?? ModelMetadataTable.resolve(provider: $0.provider, id: $0.id) } }
    /// Whether this chat's model can still be chosen: the chat is empty and usable, and no request has been accepted.
    public var canPickModel: Bool { unusableReason == nil && !isBusy && pending == nil && chat.canPickModel }
    /// The picker is offered: the feature is on, the host has a model list, and the chat's model can still change.
    public var showsModelPicker: Bool {
        AgentChatChrome.badgeOpensModelList(features: features, canPickModel: canPickModel, hasModelList: makeModelPicker() != nil)
    }
    /// The empty chat offers "Add an API key": there is a model, and its provider has no key.
    public var offersAddingKey: Bool { nextModel != nil && !hasKeyForNextRequest }

    public func makeModelPicker() -> ModelPickerModel? { host?.makeModelPicker(.chat, current: headerModel) }

    /// Chooses the model for this chat only; the host's default stays as it is. Refused once the chat has a request.
    public func pickModel(_ ref: ModelRef) {
        guard canPickModel else { return }
        do { try chat.pickModel(ref) } catch {
            handle(error)
            return
        }
        needsKey = false
        lastError = nil
    }

    /// Asks the host for a key, for the next request's provider.
    public func requestAPIKey() {
        needsKey = true
        host?.requestAPIKey(for: nextProvider ?? .anthropic)
    }

    // MARK: Load

    /// Reads the saved thread. A damaged one sets `unusableReason` instead of being overwritten.
    public func load() {
        do { try chat.load() } catch { handle(error) }
        syncAnswerDraft()
        refreshChats()
        titleActiveChatIfNeeded()
        denyHiddenApproval()
    }

    /// Starts a fresh draft when the pending questions are new; keeps the user's choices while they stay the same.
    public func syncAnswerDraft() {
        let questions = pendingAsk?.questions ?? []
        if answerDraft.questions != questions { answerDraft = AgentAnswerDraft(questions: questions) }
    }

    /// Reports a failure of an operation the host runs on the chat (a checkpoint, say) the way the view model reports its
    /// own: a damaged thread needs New chat, anything else is a notice (`lastError`).
    public func handle(_ error: any Error) {
        switch error {
        case is AgentThreadError, AgentChatError.snapshotCounterExhausted:
            unusableReason = error.localizedDescription
            unusableDetail = (error as? AgentThreadError)?.diagnosticDetail ?? String(describing: error)
        case AgentChatError.busy, AgentChatError.awaitingAnswer, AgentChatError.noPendingQuestion,
             AgentChatError.noPausedRequest, AgentChatError.noInterruptedRequest, AgentChatError.noFailedRequest,
             is CancellationError: break
        default: lastError = error.localizedDescription
        }
    }

    // MARK: Screen presence

    /// The chat view reports whether it is on screen. A request that needs the app open (to run it) waits for this.
    public func visibilityChanged(_ isVisible: Bool) { host?.chatVisibilityDidChange(isVisible: isVisible) }
}

/// Switches for screenshot scenes and the scenario harness. Everything is off by default.
public struct AgentChatDebugOptions: Equatable, Sendable {
    /// Open the first request's log on launch.
    public var expandsFirstRequest = false
    /// Open the transcript scrolled to its end.
    public var scrollsToEndOnOpen = false
    /// The empty chat starts scrolled to the bottom (at accessibility sizes).
    public var startsScrolledToBottom = false
    /// Open the transcript scrolled this many points down.
    public var scrollOffset: Double?
    /// Open the first archived chat's rename or delete panel in the chat list.
    public var chatListPanel: ChatListPanel?

    public enum ChatListPanel: Sendable { case rename, delete }

    public init() {}
}
