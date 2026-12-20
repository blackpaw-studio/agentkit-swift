import AgentKit
import Foundation

/// The chat list: this project's chats, switching between them, and titles.
extension AgentChatViewModel {
    /// This project's chats: the current one (once it has a request) first, then the archived ones.
    public var chats: [ChatEntry] {
        (chat.activeMeta.map { [ChatEntry(meta: $0, isCurrent: true)] } ?? [])
            + archivedChats.map { ChatEntry(meta: $0, isCurrent: false) }
    }

    /// Chats can be swapped, deleted from the list and renamed only while nothing is running or waiting.
    public var canSwitchChats: Bool { !isBusy && chat.pendingAsk == nil && pendingPause == nil && drafts.canSwitch }

    /// A New Chat the user asks for wipes the draft, so it waits for files still being copied into it. (One the app
    /// starts itself carries the draft, copies included, so it never waits.)
    public var canStartNewChat: Bool { !isBusy && drafts.canSwitch }

    /// Keeps the current chat in the chat list (unless it is empty) and starts a fresh one on the host's default
    /// model. If the chat can't be kept, it stays as it is and `lastError` says why.
    public func newChat() { startNewChat(keepingDraft: false) }

    /// `keepingDraft` is for a new chat the app starts itself (the screenshot): the typed text and valid chips move to
    /// the new chat instead of being wiped. A New Chat the user asks for clears the draft.
    public func startNewChat(keepingDraft: Bool) {
        guard !isBusy, keepingDraft || drafts.canSwitch else { return }
        guard let model = host?.defaultModel else { requestAPIKey(); return }
        do { try chat.newChat(model: model.id, provider: model.provider) } catch {
            lastError = error.localizedDescription
            refreshChats()
            return
        }
        lastError = nil
        resetTransientState()
        if keepingDraft { dropRejectedChips() } else { clearDraft() }
        refreshChats()
    }

    /// A draft carried into a new chat keeps only the files that were accepted.
    private func dropRejectedChips() {
        composer.draft.chips.filter { $0.staged == nil }.forEach { composer.remove($0.id) }
    }

    /// Drops the unsent text and chips, and deletes the staged files.
    public func clearDraft() {
        composer.discard()
        composer.store.text = ""
    }

    /// Makes an archived chat the current one, keeping the current chat in the list. Ignored while a request runs or
    /// waits. A chat that can't be read still becomes current, with the usual "start a new chat" notice.
    public func reopen(_ id: UUID) {
        guard canSwitchChats else { return }
        resetTransientState()
        let leaving = chat.chatID
        if leaving == nil { composer.discard() }
        do { try chat.reopen(id: id); lastError = nil } catch { handle(error) }
        drafts.switchChat(from: leaving, to: chat.chatID)  // can't be refused: canSwitchChats said no staging
        syncAnswerDraft()
        refreshChats()
        titleActiveChatIfNeeded()
    }

    /// Removes an archived chat and its undo history. The current chat can't be deleted from the list.
    public func deleteChat(_ id: UUID) {
        guard canSwitchChats else { return }
        do { try chat.deleteArchived(id: id); lastError = nil } catch { lastError = error.localizedDescription }
        composer.deleteStaged(drafts.forget(id))
        refreshChats()
    }

    /// A user's title for a chat, current or archived. It is never replaced by a generated one.
    public func renameChat(_ id: UUID, _ title: String) {
        do { try chat.rename(id: id, title: title) } catch { lastError = error.localizedDescription }
        refreshChats()
        host?.chatTitleDidChange(chatID: id, title: chats.first { $0.id == id }?.meta.title)
    }

    public func refreshChats() { archivedChats = chat.archivedChats() }

    // MARK: Titles

    /// Titles the current chat once it has a first request and no title. The task holds the chat's id, not the chat,
    /// so the title lands wherever the chat is by then (New Chat may archive it while the model works).
    func titleActiveChatIfNeeded() {
        guard let thread = chat.thread, let first = thread.requests.first,
              let meta = chat.ensureMeta(), meta.title == nil || meta.titleSource == .prompt,
              titling.insert(meta.id).inserted else { return }
        let id = meta.id, prompt = first.prompt, summary = ChatTitle.summaryText(of: thread)
        let generator = titleGenerator
        Task { [weak self] in
            let (title, source) = await generator.title(prompt: prompt, summary: summary)
            self?.titleLanded(id: id, title: title, source: source)
        }
    }

    private func titleLanded(id: UUID, title: String, source: TitleSource) {
        titling.remove(id)
        do { try chat.setTitle(chatID: id, title: title, source: source) } catch {
            lastError = error.localizedDescription
        }
        refreshChats()
        host?.chatTitleDidChange(chatID: id, title: chats.first { $0.id == id }?.meta.title)
    }
}
