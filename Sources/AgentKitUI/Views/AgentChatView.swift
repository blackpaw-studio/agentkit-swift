import AgentKit
import SwiftUI

/// The agent chat: every request with its log and outcome, a composer, and a More menu (Chats, New Chat, Undo).
///
/// The view does not present itself: put it in a sheet, an overlay or a window. It owns its `NavigationStack`, so its
/// header bar, toolbar slot and More menu work in any container; don't wrap it in another one. The host passes its
/// leading close control and any extra trailing items through `toolbar`, and a status line above the composer
/// through `status`.
public struct AgentChatView<Toolbar: ToolbarContent, Status: View>: View {
    @Bindable private var model: AgentChatViewModel
    private let features: AgentChatFeatures
    private let toolbar: Toolbar
    private let status: Status

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.agentChatTopOverlay) private var topOverlay

    public init(model: AgentChatViewModel, features: AgentChatFeatures = .all,
                @ToolbarContentBuilder toolbar: () -> Toolbar, @ViewBuilder status: () -> Status) {
        self.init(model: model, features: features, toolbarContent: toolbar(), statusContent: status())
    }

    fileprivate init(model: AgentChatViewModel, features: AgentChatFeatures, toolbarContent: Toolbar, statusContent: Status) {
        self.model = model
        self.features = features
        self.toolbar = toolbarContent
        self.status = statusContent
    }

    private var chat: AgentChat { model.chat }
    private var requests: [AgentRequestSummary] { chat.thread?.requests ?? [] }
    /// What the chat has cost so far, with the request or review in flight counted live.
    private var costTotal: ChatCostTotal { ChatCostTotal(thread: chat.thread, live: chat.liveCost) }
    private var headerModel: AgentModel? { model.headerModel }
    private var opensModelList: Bool {
        AgentChatChrome.badgeOpensModelList(features: features, canPickModel: model.canPickModel,
                                            hasModelList: model.makeModelPicker() != nil)
    }
    /// The empty chat draws its own header so the model name can be a button; the system subtitle can't be tapped.
    private var usesCustomHeader: Bool { dynamicTypeSize.isAccessibilitySize || opensModelList }

    private func headerSubtitle(cost: ChatCostTotal) -> String {
        AgentChatPresentation.headerSubtitle(modelName: AgentModelBadge.name(headerModel), provider: headerModel?.provider ?? .anthropic,
                                             contextTokens: chat.thread?.contextTokens ?? 0, cost: cost)
    }
    private var headerSubtitle: String { headerSubtitle(cost: costTotal) }
    /// The header as VoiceOver reads it: the subtitle without its symbols, then the cost in words.
    private var headerAccessibilityLabel: String {
        let base = headerSubtitle(cost: ChatCostTotal(thread: nil))
        return ([String(localized: "Agent", bundle: .module), base] + [costTotal.spokenCost]).compactMap { $0 }.joined(separator: ", ")
    }

    /// The request in flight, until its summary lands in the thread.
    private var pending: AgentChatPendingRequest? {
        model.activeRequest.flatMap { requests.count <= $0.index ? $0 : nil }
    }

    public var body: some View {
        NavigationStack {
            content
                .environment(\.screenshotStore, model.screenshotStore)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if features.contains(.chatList), chat.suggestsNewChat, model.unusableReason == nil {
                        AgentLongChatBanner(tokens: chat.thread?.contextTokens ?? 0) { model.route = .confirmNewChat }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        status
                        AgentChatInputBar(model: model)
                    }
                }
                .overlay(alignment: .top) { topOverlay }
                .navigationTitle(Text("Agent", bundle: .module))
                .agentSubtitle(usesCustomHeader ? "" : headerSubtitle)
                .navigationDestination(isPresented: route(.modelPicker)) { modelPicker }
                .inlineNavigationTitle()
                .toolbar { toolbarItems }
        }
        .confirmationDialog(confirmation?.title ?? "", isPresented: isConfirming, titleVisibility: .visible, // l10n: Confirmation
                            presenting: confirmation) { kind in
            Button(kind.actionTitle, role: .destructive) { perform(kind) } // l10n: Confirmation
                .disabled(kind == .newChat && !model.canStartNewChat)
        } message: { kind in
            Text(kind.message) // l10n: Confirmation
        }
        .sheet(isPresented: route(.chats)) {
            NavigationStack { AgentChatList(session: model) }
                .presentationDetents([.medium, .large])
        }
        .onAppear {
            model.features = features
            model.load()
            model.visibilityChanged(true)
        }
        .onChange(of: features) { _, features in model.features = features }
        .onDisappear { model.visibilityChanged(false) }
        .onChange(of: model.chat.pendingAsk?.toolUseID) { model.syncAnswerDraft() }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let reason = model.unusableReason {
            ContentUnavailableView {
                Label(String(localized: "Can't Continue This Chat", bundle: .module), systemImage: "exclamationmark.bubble")
            } description: {
                Text(reason) // l10n: AgentChatViewModel
            } actions: {
                Button(String(localized: "New Chat", bundle: .module)) { model.newChat() }.buttonStyle(.borderedProminent)
                if let detail = model.unusableDetail {
                    Button(String(localized: "Copy Details", bundle: .module)) { Pasteboard.copy(detail) }.buttonStyle(.bordered)
                }
            }
        } else if requests.isEmpty, pending == nil, chat.interrupted == nil {
            emptyState
        } else {
            AgentChatHistory(session: model, requests: requests, pending: pending, interrupted: chat.interrupted,
                             draft: $model.answerDraft, features: features,
                             onOpenSettings: model.host?.canOpenSettings == true ? { model.host?.openSettings() } : nil,
                             onAddKey: { model.requestAPIKey() },
                             onNewChat: features.contains(.chatList) ? { model.route = .confirmNewChat } : nil)
        }
    }

    /// Centred when it fits. At accessibility text sizes it always scrolls; the bottom safe-area inset (the composer)
    /// then stops the scrolled content above the composer.
    @ViewBuilder private var emptyState: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView { emptyIntro }
                .defaultScrollAnchor(model.debugOptions.startsScrolledToBottom ? .bottom : .top)
        } else {
            ViewThatFits(in: .vertical) {
                emptyIntro
                ScrollView { emptyIntro }
            }
        }
    }

    private var emptyIntro: some View {
        ContentUnavailableView {
            Label(String(localized: "Ask for Changes", bundle: .module), systemImage: "sparkles")
        } description: {
            Text(AgentChatChrome.emptyIntro(features: features)) // l10n: AgentChatChrome
        } actions: {
            if model.offersAddingKey {
                Button(String(localized: "Add an API key", bundle: .module), systemImage: "key") { model.requestAPIKey() }.buttonStyle(.bordered)
            }
            if opensModelList {
                Button { model.route = .modelPicker } label: { AgentModelBadge(model: headerModel, showsChevron: true) }
                    .accessibilityLabel(Text("Model: \(AgentModelBadge.name(headerModel))", bundle: .module))
                    .accessibilityHint(Text("Opens the model list. The choice applies to this chat only.", bundle: .module))
            } else if headerModel != nil {
                AgentModelBadge(model: headerModel)
                    .accessibilityLabel(Text("Model: \(AgentModelBadge.name(headerModel))", bundle: .module))
            }
        }
    }

    @ViewBuilder private var modelPicker: some View {
        if let picker = model.makeModelPicker() {
            ModelPickerView(picker: picker, selected: headerModel) { model.pickModel(ModelRef(provider: $0.provider, id: $0.id)) }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        toolbar
        // At accessibility sizes the system title and subtitle outgrow the bar and collide with the grabber, so the
        // header is drawn at a capped size, as system navigation bars cap their titles. An empty chat draws it too,
        // so the model name can be tapped.
        if usesCustomHeader {
            ToolbarItem(placement: .principal) { customHeader }
        }
        if AgentChatChrome.showsMoreMenu(features: features) {
            ToolbarItem(placement: .primaryAction) { moreMenu }
        }
    }

    private var moreMenu: some View {
        Menu(String(localized: "More", bundle: .module), systemImage: "ellipsis") {
            ForEach(AgentChatChrome.moreMenuItems(features: features), id: \.self) { item in
                switch item {
                case .chats:
                    Button(String(localized: "Chats", bundle: .module), systemImage: "bubble.left.and.text.bubble.right") { model.route = .chats }
                case .newChat:
                    Button(String(localized: "New Chat", bundle: .module), systemImage: "square.and.pencil") { model.route = .confirmNewChat }
                        .disabled(!model.canStartNewChat)
                case .undo:
                    Button(String(localized: "Undo Agent Changes", bundle: .module), systemImage: "arrow.uturn.backward") { model.route = .confirmUndo }
                        .disabled(!chat.canUndo)
                }
            }
        }
        .disabled(model.isRunning || model.pendingAsk != nil)
    }

    @ViewBuilder private var customHeader: some View {
        Group {
            if opensModelList { pickableHeader } else { plainHeader }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var headerSubtitleText: some View { Text(headerSubtitle).font(.caption).multilineTextAlignment(.center) } // l10n: AgentChatPresentation

    /// Title and subtitle as one element, read with the cost in words.
    private var plainHeader: some View {
        VStack(spacing: 0) {
            Text("Agent", bundle: .module).font(.headline)
            // Wraps rather than truncating: the cost is the part at the end.
            headerSubtitleText.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headerAccessibilityLabel) // l10n: AgentChatPresentation
        .accessibilityAddTraits(.isHeader)
    }

    /// An empty chat: the model name is a button into the model list (this chat only).
    private var pickableHeader: some View {
        VStack(spacing: 0) {
            Text("Agent", bundle: .module).font(.headline).accessibilityAddTraits(.isHeader)
            Button { model.route = .modelPicker } label: {
                HStack(spacing: 3) {
                    headerSubtitleText.fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
                }
                .font(.caption).foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Model: \(AgentModelBadge.name(headerModel))", bundle: .module))
            .accessibilityHint(Text("Opens the model list. The choice applies to this chat only.", bundle: .module))
        }
    }

    // MARK: Routes and confirmations

    private func route(_ target: AgentChatRoute) -> Binding<Bool> {
        Binding(get: { model.route == target }, set: { isOn in
            if isOn { model.route = target } else if model.route == target { model.route = .transcript }
        })
    }

    private enum Confirmation: Identifiable {
        case newChat, undo

        var id: Self { self }
        var title: String {
            self == .newChat ? String(localized: "Start a New Chat?", bundle: .module) : String(localized: "Undo Agent Changes?", bundle: .module)
        }
        var actionTitle: String {
            self == .newChat ? String(localized: "New Chat", bundle: .module) : String(localized: "Undo Changes", bundle: .module)
        }
        var message: String {
            switch self {
            case .newChat:
                String(localized: "This chat is kept in Chats, so you can reopen it and keep going. Your files stay as they are.",
                       bundle: .module)
            case .undo:
                String(localized: "The files the agent can change go back to how they were before the last request. Edits you made to them by hand since then, including changes made in other chats, are lost too.",
                       bundle: .module)
            }
        }
    }

    private var confirmation: Confirmation? {
        switch model.route {
        case .confirmNewChat: .newChat
        case .confirmUndo: .undo
        default: nil
        }
    }

    private func perform(_ kind: Confirmation) {
        switch kind {
        case .newChat: model.newChat()
        case .undo: model.undo()
        }
    }

    private var isConfirming: Binding<Bool> {
        Binding(get: { confirmation != nil }, set: { if !$0, confirmation != nil { model.route = .transcript } })
    }
}

public extension AgentChatView where Toolbar == AgentChatNoToolbar {
    init(model: AgentChatViewModel, features: AgentChatFeatures = .all, @ViewBuilder status: () -> Status) {
        self.init(model: model, features: features, toolbarContent: AgentChatNoToolbar(), statusContent: status())
    }
}

public extension AgentChatView where Status == EmptyView {
    init(model: AgentChatViewModel, features: AgentChatFeatures = .all, @ToolbarContentBuilder toolbar: () -> Toolbar) {
        self.init(model: model, features: features, toolbarContent: toolbar(), statusContent: EmptyView())
    }
}

public extension AgentChatView where Toolbar == AgentChatNoToolbar, Status == EmptyView {
    init(model: AgentChatViewModel, features: AgentChatFeatures = .all) {
        self.init(model: model, features: features, toolbarContent: AgentChatNoToolbar(), statusContent: EmptyView())
    }
}

extension View {
    /// The system subtitle under the title (iOS 26+); earlier systems show the title alone.
    @ViewBuilder fileprivate func agentSubtitle(_ text: String) -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            navigationSubtitle(text) // l10n: AgentChatPresentation
        } else { self }
        #else
        self
        #endif
    }

    /// A hard scroll-edge effect at the top (iOS 26+), so text scrolling under the bar stays legible.
    @ViewBuilder func hardTopScrollEdge() -> some View {
        if #available(iOS 26, macOS 26, *) { scrollEdgeEffectStyle(.hard, for: .top) } else { self }
    }
}

/// Above 150K context tokens: every request resends the whole chat, so suggest starting over.
private struct AgentLongChatBanner: View {
    let tokens: Int
    let onNewChat: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "text.bubble.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("This chat is getting long", bundle: .module).font(.subheadline.weight(.semibold))
                Text("It's \(AgentFormat.tokens(tokens)) tokens, and each request sends all of it again. A new chat is faster and cheaper; your files stay as they are.", bundle: .module)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(String(localized: "New Chat", bundle: .module), action: onNewChat)
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(.orange)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { Rectangle().fill(.bar).overlay(Color.orange.opacity(0.12)) }
        .overlay(alignment: .bottom) { Divider() }
    }
}
