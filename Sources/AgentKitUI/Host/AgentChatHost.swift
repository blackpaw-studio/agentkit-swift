import AgentKit
import Foundation

/// A line under the latest request that says what became of its build (for example "App launched").
public struct AgentChatResultLine: Equatable, Sendable {
    public enum Tone: Sendable, Equatable { case neutral, success, warning, failure }

    public var systemImage: String
    public var text: String
    public var tone: Tone
    /// Shows a spinner instead of the image.
    public var isInProgress: Bool

    public init(systemImage: String, text: String, tone: Tone = .neutral, isInProgress: Bool = false) {
        self.systemImage = systemImage
        self.text = text
        self.tone = tone
        self.isInProgress = isInProgress
    }
}

/// What the app around the chat provides. `AgentChatViewModel` owns the chat's UI state; everything that depends on
/// the host (its keys, its model list, what happens after a request) comes through here. Every member has a default,
/// so a minimal host implements nothing.
@MainActor
public protocol AgentChatHost: AnyObject {
    // MARK: Models and keys

    /// The model a new chat starts on (the user's default). Nil: a chat only ever uses its own thread's model.
    var defaultModel: AgentModel? { get }
    /// A thread's provider and model ID as a model: its window, prices and image support.
    func resolveModel(_ ref: ModelRef) -> AgentModel
    /// The model list for the picker. Nil hides the picker, whatever `AgentChatFeatures` says.
    func makeModelPicker(_ mode: ModelPickerModel.Mode, current: AgentModel?) -> ModelPickerModel?
    /// Whether a request to this model's provider can be sent now (its key is stored, or its endpoint configured).
    func hasKey(for ref: ModelRef) -> Bool
    /// The user needs a key for `provider`: present whatever adds one. The host clears `AgentChatViewModel.needsKey`
    /// when that UI goes away.
    func requestAPIKey(for provider: ModelProvider)
    /// Whether the host has a settings screen for "Agent Settings" (shown on a failed request that points at it).
    var canOpenSettings: Bool { get }
    func openSettings()

    // MARK: What the host shows

    /// What became of the build the request at `index` made, shown under the latest request. Nil: nothing.
    func resultLine(forRequest index: Int) -> AgentChatResultLine?
    /// Extra non-blocking notices at the end of the transcript, after the chat's own (an error writing run files).
    var notices: [String] { get }
    /// A standing note above the composer (for example, whether requests can run in the background).
    var composerNote: String? { get }

    // MARK: Request lifecycle

    /// A request is about to run: take the idle-timer lock, start the run record, begin background work. The request
    /// starts once this returns, so a host that must finish setting something up first (a background task) awaits it here.
    func requestWillStart() async
    /// The running request's log or phase changed; `newEntries` are the log entries not reported before.
    func requestProgressDidChange(runner: AgentRunner, newEntries: [AgentLogEntry])
    /// The request ended (`summary` is nil when it failed before or during the run). It is no longer running, and the
    /// chat counts as wrapping up until this returns, so a host that launches the build does it here.
    func requestDidFinish(_ summary: AgentRequestSummary?) async
    /// Writes unsaved edits to disk before the files are rewritten (Undo). False if some couldn't be saved.
    func saveUnsavedEdits() -> Bool
    /// The files on disk changed under the host's editor (a file write, a request's end, Undo).
    func projectFilesChanged()
    /// The chat came on screen or left it.
    func chatVisibilityDidChange(isVisible: Bool)
    /// The unsent draft changed.
    func composerDidChange(_ draft: AttachmentDraft)
    /// A chat's title was generated or renamed (`title` nil when it has none): a host that records it elsewhere updates.
    func chatTitleDidChange(chatID: UUID, title: String?)
}

public extension AgentChatHost {
    var defaultModel: AgentModel? { nil }
    func resolveModel(_ ref: ModelRef) -> AgentModel { ModelMetadataTable.resolve(provider: ref.provider, id: ref.id) }
    func makeModelPicker(_ mode: ModelPickerModel.Mode, current: AgentModel?) -> ModelPickerModel? { nil }
    func hasKey(for ref: ModelRef) -> Bool { true }
    func requestAPIKey(for provider: ModelProvider) {}
    var canOpenSettings: Bool { false }
    func openSettings() {}
    func resultLine(forRequest index: Int) -> AgentChatResultLine? { nil }
    var notices: [String] { [] }
    var composerNote: String? { nil }
    func requestWillStart() async {}
    func requestProgressDidChange(runner: AgentRunner, newEntries: [AgentLogEntry]) {}
    func requestDidFinish(_ summary: AgentRequestSummary?) async {}
    func saveUnsavedEdits() -> Bool { true }
    func projectFilesChanged() {}
    func chatVisibilityDidChange(isVisible: Bool) {}
    func composerDidChange(_ draft: AttachmentDraft) {}
    func chatTitleDidChange(chatID: UUID, title: String?) {}
}
