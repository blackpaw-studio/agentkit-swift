import AgentKit
import SwiftUI

/// The bar at the bottom of the chat: the prompt field with Send and Stop, or Continue and Cancel while the agent
/// asks, or Resume after a relaunch paused the run.
struct AgentChatInputBar: View {
    @Bindable var model: AgentChatViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isFieldFocused: Bool

    private var composer: AttachmentComposer { model.composer }
    private var trimmedDraft: String { model.draftText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        bar
            .onChange(of: model.incoming.files, initial: true) { takeIncomingFiles() }
            .onChange(of: composer.draft) { _, draft in model.host?.composerDidChange(draft) }
            .onChange(of: model.returnedDraft, initial: true) { takeReturnedDraft() }
    }

    @ViewBuilder private var bar: some View {
        if model.pendingAsk != nil {
            if model.pendingAsk?.approval == nil { answerBar } else { approvalBar }
        } else if isPausedAfterRelaunch { resumeBar } else { promptBar }
    }

    /// Files handed to this chat from outside (the run bar's screenshot) become chips, and the field takes focus so the
    /// user can say what's wrong. Nothing is sent.
    private func takeIncomingFiles() {
        let files = model.incoming.take()
        guard !files.isEmpty else { return }
        Task {
            await composer.add(files: files)
            files.forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) }
            isFieldFocused = true
        }
    }

    /// Steering text a cancelled or failed request handed back lands in the field, ahead of anything typed since.
    private func takeReturnedDraft() {
        guard let text = model.takeReturnedDraft() else { return }
        model.draftText = [text, trimmedDraft].filter { !$0.isEmpty }.joined(separator: "\n\n")
        isFieldFocused = true
    }

    /// The app was closed while the request waited to run the app: nothing is running until the user continues.
    private var isPausedAfterRelaunch: Bool { model.pendingPause != nil && !model.isRunning }

    private var resumeBar: some View {
        actionBar {
            Button(String(localized: "Stop", bundle: .module), role: .cancel, action: model.cancel)
                .chatSecondaryAction()
        } primary: {
            Button {
                model.resumePaused()
            } label: {
                Text("Resume", bundle: .module).frame(maxWidth: .infinity)
            }
            .chatPrimaryAction()
        }
        .chatInputChrome()
    }

    /// Secondary and primary buttons side by side; stacked with the primary on top at accessibility text sizes,
    /// where side by side would hyphenate the labels.
    private func actionBar<Secondary: View, Primary: View>(
        @ViewBuilder secondary: () -> Secondary, @ViewBuilder primary: () -> Primary
    ) -> some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if isStacked { primary(); secondary() } else { secondary(); primary() }
        }
    }

    /// While the agent asks to use a network domain, the card carries Allow and Don't Allow; the bar only cancels.
    private var approvalBar: some View {
        Button(String(localized: "Cancel Request", bundle: .module), role: .cancel, action: model.cancel)
            .chatSecondaryAction()
            .frame(maxWidth: .infinity)
            .chatInputChrome()
    }

    /// While the agent waits for answers, the prompt field gives way to Continue and Cancel.
    private var answerBar: some View {
        actionBar {
            Button(String(localized: "Cancel", bundle: .module), role: .cancel, action: model.cancel)
                .chatSecondaryAction()
        } primary: {
            Button {
                model.answer(model.answerDraft.answers)
            } label: {
                Text("Continue", bundle: .module).frame(maxWidth: .infinity)
            }
            .chatPrimaryAction()
            .disabled(!model.answerDraft.canContinue || !model.isAnswerReady)
        }
        .chatInputChrome()
    }

    /// iOS 26+: the field and Send/Stop float together in one glass shape over the history, as in Messages.
    /// Earlier systems keep the opaque bar with a filled field.
    private var promptBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !composer.isEmpty { AttachmentChips(composer: composer, floating: true) }
            if !model.supportsAttachments {
                Text("Start a new chat to attach files.", bundle: .module)
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
            }
            if let note = model.host?.composerNote {
                // Capped so a standing note above the composer leaves the transcript room at the largest sizes.
                Text(note) // l10n: AgentChatHost
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
                    .fixedSize(horizontal: false, vertical: true)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            promptField
        }
        .chatInputChrome()
    }

    private var promptField: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if model.supportsAttachments {
                AttachmentPaperclip(composer: composer)
                    .disabled(model.isRunning || model.unusableReason != nil)
            }
            TextField(placeholder, text: $model.draftText, axis: .vertical) // l10n: placeholder
                .focused($isFieldFocused)
                .lineLimit(1...5)
                .padding(.vertical, 11)
                .chatFieldFill()
                .disabled(isComposerDisabled)
                .pasteImagesAsAttachments(into: composer, isEnabled: model.supportsAttachments && !model.isRunning)
                .onSubmit { model.send() }
            if model.isRunning {
                if !trimmedDraft.isEmpty { sendButton }
                Button(action: model.cancel) {
                    Image(systemName: "stop.circle.fill").font(.title).symbolRenderingMode(.hierarchical)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .tint(.red)
                .accessibilityLabel(Text("Cancel", bundle: .module))
            } else {
                sendButton
            }
        }
        .chatComposerShape()
    }

    private var sendButton: some View {
        Button { model.send() } label: {
            Image(systemName: "arrow.up.circle.fill").font(.title)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .disabled(isSendDisabled)
        .accessibilityLabel(model.isRunning ? String(localized: "Add to request", bundle: .module)
            : String(localized: "Send", bundle: .module))
    }

    /// While the agent works the field takes text to add to the request (it queues until the agent's next step); a
    /// review of a finished request keeps it locked.
    private var placeholder: String {
        if model.isReviewing { return String(localized: "Reviewing…", bundle: .module) }
        return model.isRunning ? String(localized: "Add to this request", bundle: .module)
            : String(localized: "Ask for a change", bundle: .module)
    }
    private var isComposerDisabled: Bool { model.isReviewing || model.unusableReason != nil }
    private var isSendDisabled: Bool {
        model.isRunning ? trimmedDraft.isEmpty : !composer.canSend(text: model.draftText) || model.unusableReason != nil
    }
}

/// The chat's input styling: floating Liquid Glass on iOS 26+, the opaque bar before.
private extension View {
    private static var composerShape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    /// Where the bar sits: floating with a margin over the history, or full width on the bar material with a divider.
    @ViewBuilder func chatInputChrome() -> some View {
        if #available(iOS 26, macOS 26, *) {
            padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)
        } else {
            padding(.horizontal, 16).padding(.vertical, 10)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
        }
    }

    /// The field and its button share one glass shape; before iOS 26 the field alone gets a fill.
    @ViewBuilder func chatComposerShape() -> some View {
        if #available(iOS 26, macOS 26, *) {
            padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 2)
                .glassEffect(.regular, in: Self.composerShape)
        } else {
            self
        }
    }

    @ViewBuilder func chatFieldFill() -> some View {
        if #available(iOS 26, macOS 26, *) {
            self
        } else {
            padding(.horizontal, 14)
                .background(Color.tertiaryFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    @ViewBuilder func chatSecondaryAction() -> some View {
        if #available(iOS 26, macOS 26, *) {
            buttonStyle(.glass).controlSize(.large)
        } else {
            buttonStyle(.bordered).controlSize(.large)
        }
    }

    @ViewBuilder func chatPrimaryAction() -> some View {
        if #available(iOS 26, macOS 26, *) {
            buttonStyle(.glassProminent).controlSize(.large)
        } else {
            buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
}
