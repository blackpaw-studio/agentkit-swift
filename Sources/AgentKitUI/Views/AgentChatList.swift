import AgentKit
import SwiftUI

/// This project's chats: the current one pinned on top, the archived ones below, newest first. Tap an archived chat
/// to reopen it and keep going, swipe to delete it, long-press to rename. Presented from the chat sheet's ⋯ menu.
struct AgentChatList: View {
    let session: AgentChatViewModel
    /// Relative dates are computed against this, so screenshots can pin it.
    var now: @MainActor () -> Date = { Date() }

    @Environment(\.dismiss) private var dismiss
    @State private var renaming: AgentChatViewModel.ChatEntry?
    @State private var renameDraft = ""
    @State private var deleting: AgentChatViewModel.ChatEntry?

    private var current: [AgentChatViewModel.ChatEntry] { session.chats.filter(\.isCurrent) }
    private var archived: [AgentChatViewModel.ChatEntry] { session.chats.filter { !$0.isCurrent } }

    var body: some View {
        Group {
            if session.chats.isEmpty { emptyState } else { list }
        }
        .navigationTitle(Text("Chats", bundle: .module))
        .inlineNavigationTitle()
        .toolbar { ToolbarItem(placement: .cancellationAction) { ChatCloseButton() } }
        .alert(String(localized: "Rename Chat", bundle: .module), isPresented: isRenaming, presenting: renaming) { entry in
            TextField(String(localized: "Title", bundle: .module), text: $renameDraft)
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {}
            Button(String(localized: "Save", bundle: .module)) { session.renameChat(entry.id, renameDraft) }
        }
        .confirmationDialog(String(localized: "Delete This Chat?", bundle: .module), isPresented: isDeleting, titleVisibility: .visible, presenting: deleting) { entry in
            Button(String(localized: "Delete Chat", bundle: .module), role: .destructive) { session.deleteChat(entry.id) }
        } message: { _ in
            Text("Its conversation and undo history are removed. Your files stay as they are.", bundle: .module)
        }
        .task { await openDemoPanelIfAsked() }
        .onAppear { session.refreshChats() }
    }

    private var list: some View {
        List {
            if !current.isEmpty {
                Section(String(localized: "Current", bundle: .module)) { ForEach(current) { row($0) } }
            }
            if !archived.isEmpty {
                Section(String(localized: "Earlier", bundle: .module)) { ForEach(archived) { row($0) } }
            }
        }
        .insetGroupedListStyle()
    }

    private var emptyState: some View {
        ContentUnavailableView(String(localized: "No Chats Yet", bundle: .module), systemImage: "bubble.left.and.text.bubble.right",
                               description: Text("Chats you start in this project are kept here.", bundle: .module))
    }

    private func row(_ entry: AgentChatViewModel.ChatEntry) -> some View {
        Button {
            if !entry.isCurrent { session.reopen(entry.id) }
            dismiss()
        } label: {
            AgentChatRow(meta: entry.meta, isCurrent: entry.isCurrent, now: now())
        }
        .buttonStyle(.plain)
        .disabled(!entry.isCurrent && !session.canSwitchChats)
        .contextMenu {
            Button(String(localized: "Rename", bundle: .module), systemImage: "pencil") { beginRename(entry) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !entry.isCurrent {
                Button(String(localized: "Delete", bundle: .module), systemImage: "trash", role: .destructive) { deleting = entry }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button(String(localized: "Rename", bundle: .module), systemImage: "pencil") { beginRename(entry) }.tint(.indigo)
        }
    }

    static func requestCountText(_ count: Int) -> String {
        String(localized: "\(count) requests", bundle: .module)
    }

    private func beginRename(_ entry: AgentChatViewModel.ChatEntry) {
        renameDraft = entry.meta.title ?? ""
        renaming = entry
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    /// Screenshot scenes: open the rename or delete panel on the first archived chat.
    private func openDemoPanelIfAsked() async {
        guard let target = archived.first, let panel = session.debugOptions.chatListPanel else { return }
        try? await Task.sleep(for: .milliseconds(500))
        switch panel {
        case .rename: beginRename(target)
        case .delete: deleting = target
        }
    }
}

private struct AgentChatRow: View {
    let meta: AgentChatMeta
    let isCurrent: Bool
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(meta.title ?? ChatTitle.untitled) // l10n: ChatTitle
                    .font(.body.weight(.medium))
                    .foregroundStyle(meta.title == nil ? .secondary : .primary)
                    .lineLimit(2)
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isCurrent {
                Text("Current", bundle: .module)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.tint.opacity(0.14), in: Capsule())
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var detail: String {
        let count = meta.requestCount == 0 ? String(localized: "Interrupted", bundle: .module)
            : AgentChatList.requestCountText(meta.requestCount)
        return "\(count) · \(Self.relative(meta.updatedAt, now: now))"
    }

    static func relative(_ date: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
