import AgentKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The chat's requests, oldest first: what was asked, a compact log (collapsed once the request is done) and the
/// outcome. The request in flight shows its live log; the latest finished one also says what happens next.
struct AgentChatHistory: View {
    let session: AgentChatViewModel
    let requests: [AgentRequestSummary]
    let pending: AgentChatPendingRequest?
    let interrupted: AgentInterruptedRequest?
    @Binding var draft: AgentAnswerDraft
    let features: AgentChatFeatures
    let onOpenSettings: (() -> Void)?
    let onAddKey: () -> Void
    let onNewChat: (() -> Void)?

    @State private var expanded: Set<Int>
    private static let bottomID = "agent-chat-bottom"
    /// Whether feed updates bring the newest rows into view: only while the reader is at the bottom.
    @State private var follow = AgentFeedFollow()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: AgentChatViewModel, requests: [AgentRequestSummary], pending: AgentChatPendingRequest?,
         interrupted: AgentInterruptedRequest?, draft: Binding<AgentAnswerDraft>, features: AgentChatFeatures,
         onOpenSettings: (() -> Void)?, onAddKey: @escaping () -> Void, onNewChat: (() -> Void)?) {
        self.session = session
        self.requests = requests
        self.pending = pending
        self.interrupted = interrupted
        _draft = draft
        self.features = features
        self.onOpenSettings = onOpenSettings
        self.onAddKey = onAddKey
        self.onNewChat = onNewChat
        _expanded = State(initialValue: session.debugOptions.expandsFirstRequest ? [0] : [])
    }

    private var options: AgentChatDebugOptions { session.debugOptions }

    /// The user turn of the request at `position`: what was typed, never the context the app added to the message.
    private var turns: [AgentChatUserTurn] { session.userTurns }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(requests.enumerated()), id: \.element.index) { position, request in
                    Section {
                        turnRows(turns.first { $0.id == .request(position: position) })
                        answeredRounds(of: request)
                        finished(request)
                    } header: {
                        AgentRequestHeader(number: request.index + 1, startedAt: request.startedAt)
                    }
                }
                if let interrupted { interruptedSection(interrupted) }
                if let pending { activeSection(pending) }
                notices
                Color.clear.frame(height: 1).listRowBackground(Color.clear).id(Self.bottomID)
            }
            .insetGroupedListStyle()
            .hardTopScrollEdge()
            .defaultScrollAnchor(.bottom)
            .tracksFeedFollow($follow)
            .overlay(alignment: .bottom) {
                if follow.showsJumpToLatest {
                    AgentJumpToLatestButton {
                        follow = follow.jumpedToLatest()
                        scrollToEnd(proxy)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: follow.showsJumpToLatest)
            .onChange(of: session.chat.currentRunner?.log.count) { followEnd(proxy) }
            .onChange(of: session.stream) { followEnd(proxy) }
            .onChange(of: session.queuedSteer.count) { followEnd(proxy) }
            .onChange(of: pending?.index) { _, index in
                guard index != nil else { return }
                follow = follow.newRequest()
                followEnd(proxy)
            }
            // Once per new ask, bring the top of the first question into view. The cards are laid out, and the sheet
            // has finished growing to the large detent, a moment after the questions arrive (or the sheet opens).
            .task(id: session.pendingAsk?.toolUseID) {
                guard let firstQuestionID = session.pendingAsk?.questions.first?.id else { return }
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                    proxy.scrollTo(firstQuestionID, anchor: .top)
                }
            }
            .onChange(of: requests.count) { followEnd(proxy) }
            // Screenshot scenes bring their card's end into view, even at the largest text size.
            .task {
                if let offset = options.scrollOffset {
                    try? await Task.sleep(for: .milliseconds(900))
                    // Rows below the fold are laid out lazily, so the content grows as the offset steps toward the target.
                    for step in 1...4 {
                        Self.scrollTranscript(toOffset: offset * CGFloat(step) / 4)
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    return
                }
                guard options.scrollsToEndOnOpen else { return }
                try? await Task.sleep(for: .milliseconds(600))
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }

    /// The prompt as typed and the files sent with it.
    @ViewBuilder private func turnRows(_ turn: AgentChatUserTurn?) -> some View {
        if let turn {
            AgentPromptRow(prompt: turn.prompt)
            AgentAttachmentRow(attachments: turn.attachments, directory: session.attachmentDirectory)
        }
    }

    /// DEBUG screenshot helper: sets the content offset of the sheet's list (the largest scroll view on screen).
    private static func scrollTranscript(toOffset offset: CGFloat) {
        #if DEBUG && canImport(UIKit)
        func scrollViews(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        let lists = windows.flatMap { scrollViews(in: $0) }.filter { $0 is UICollectionView || $0 is UITableView }
        guard let list = lists.max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
        list.setContentOffset(CGPoint(x: 0, y: offset - list.adjustedContentInset.top), animated: false)
        #endif
    }

    /// Brings the newest row into view after a feed update, unless the reader has scrolled away from it. Without
    /// animation: updates land up to ten times a second, so an animated scroll would nearly always be in flight, and
    /// one in flight overrides the reader's drag before the feed can tell it started.
    private func followEnd(_ proxy: ScrollViewProxy) {
        guard follow.scrollsOnUpdate else { return }
        proxy.scrollTo(Self.bottomID, anchor: .bottom)
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
    }

    // MARK: Active request

    /// The request in flight, or paused on a question: its live log and, while asking, the question cards. After a
    /// relaunch there is no runner, so a paused request shows the log its pending record saved.
    @ViewBuilder private func activeSection(_ pending: AgentChatPendingRequest) -> some View {
        Section {
            turnRows(turns.first { $0.id == .active })
            if let runner = session.chat.currentRunner, session.isRunning {
                AgentLogView(rows: AgentLogPresentation.rows(from: runner.log, phase: runner.phase, hunks: runner.hunks),
                             stream: session.stream.visible(in: runner.phase),
                             status: session.pendingAsk == nil ? (AgentRunHeader.status(runner.phase) ?? String(localized: "Finishing", bundle: .module)) : nil)
            } else if let paused = session.chat.thread?.pendingRequest {
                AgentLogView(rows: AgentLogPresentation.rows(from: paused.progress.log, phase: .idle),
                             stream: AgentStreamText(), status: nil)
            } else {
                AgentLogView(rows: [], stream: AgentStreamText(), status: String(localized: "Starting", bundle: .module))
            }
            ForEach(session.queuedSteer) { note in
                AgentQueuedSteerRow(note: note) { session.withdrawSteer(note.id) }
            }
            if let batch = session.pendingAsk {
                if let approval = batch.approval, features.contains(.networkApproval) {
                    NetworkApprovalCard(approval: approval) { allow in
                        session.answer([AgentAnswer(questionID: RequestNetworkAccess.questionID,
                                                    choice: allow ? RequestNetworkAccess.allow : RequestNetworkAccess.deny)])
                    }
                } else {
                    AgentQuestionCards(batch: batch, draft: $draft)
                }
            }
        } header: {
            if let runner = session.chat.currentRunner, session.isRunning {
                AgentLiveRequestHeader(number: pending.index + 1, turn: runner.turns, costUSD: runner.costUSD,
                                       activeSeconds: runner.activeSeconds(at:))
            } else {
                AgentRequestHeader(number: pending.index + 1, startedAt: nil)
            }
        }
    }

    // MARK: Interrupted request

    /// A request the app was closed in the middle of: what was asked, what it had done, and Continue. Typing a new
    /// message instead gives it up.
    private func interruptedSection(_ cut: AgentInterruptedRequest) -> some View {
        Section {
            turnRows(turns.first { $0.id == .interrupted })
            if !cut.log.isEmpty {
                AgentLogView(rows: AgentLogPresentation.rows(from: cut.log, phase: .idle),
                             stream: AgentStreamText(), status: nil)
            }
            AgentInterruptedRow(onContinue: session.continueInterrupted)
        } header: {
            AgentRequestHeader(number: cut.index + 1, startedAt: cut.startedAt)
        }
    }

    // MARK: Finished request

    @ViewBuilder private func finished(_ request: AgentRequestSummary) -> some View {
        let digest = AgentRequestDigest(request)
        let outcome = AgentRequestOutcome(label: request.outcome, detail: request.outcomeDetail)
        // The agent's reply sits between the user's message and the stats, whatever the outcome.
        if let reply = session.chat.thread?.reply(for: request) { AgentReplyView(text: reply) }
        DisclosureGroup(isExpanded: expansion(of: request.index)) {
            AgentLogView(rows: AgentLogPresentation.rows(from: request.log, phase: .finished(.cancelled)),
                         stream: AgentStreamText(), status: nil)
            if let detail = outcome.detail { AgentDetailText(text: detail) }
        } label: {
            Label {
                Text(digest.stats).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) // l10n: AgentRequestDigest
            } icon: {
                Image(systemName: "list.bullet.rectangle").foregroundStyle(.secondary)
            }
        }
        let retry = session.retryableRequest?.index == request.index ? session.retry : nil
        if let live = latestOutcome(for: request) {
            AgentLatestOutcomeRow(summary: live, filesChanged: digest.filesChanged,
                                  result: live.launches ? session.host?.resultLine(forRequest: request.index) : nil, onRetry: retry,
                                  onNewChat: live.offersNewChat ? onNewChat : nil,
                                  onOpenSettings: onOpenSettings, onAddKey: onAddKey)
            ForEach(Array(live.diagnostics.prefix(Self.diagnosticsShown).enumerated()), id: \.offset) { _, diagnostic in
                AgentDiagnosticRow(diagnostic: diagnostic)
            }
        } else {
            AgentOutcomeRow(outcome: outcome, filesChanged: digest.filesChanged, onRetry: retry)
        }
        reviewSection(of: request)
    }

    /// The Review button and the latest review, for a request that changed files (and its saved review, whatever is
    /// running now).
    @ViewBuilder private func reviewSection(of request: AgentRequestSummary) -> some View {
        let state = session.reviewState(of: request)
        let error = session.reviewErrors[request.index]
        if state != .hidden || request.review != nil || error != nil {
            AgentReviewSection(request: request, state: state, error: error,
                               onReview: { session.review(requestIndex: request.index) }, onCancel: session.cancelReview,
                               onFix: { session.fixReviewFindings(of: request, selected: $0) })
        }
    }

    private static let diagnosticsShown = 3

    @ViewBuilder private func answeredRounds(of request: AgentRequestSummary) -> some View {
        if let thread = session.chat.thread {
            let rounds = AgentQuestionHistory.rounds(in: thread, request: request.index)
            if !rounds.isEmpty { AgentAnsweredRounds(rounds: rounds) }
        }
    }

    /// The latest request, while its runner is still around and no Undo has changed the files since.
    private func latestOutcome(for request: AgentRequestSummary) -> AgentOutcomeSummary? {
        guard request.index == requests.last?.index, pending == nil, !session.didUndo else { return nil }
        return session.outcomeSummary
    }

    private func expansion(of index: Int) -> Binding<Bool> {
        Binding(get: { expanded.contains(index) },
                set: { if $0 { expanded.insert(index) } else { expanded.remove(index) } })
    }

    // MARK: Notices

    @ViewBuilder private var notices: some View {
        let undone = String(localized: "Agent changes undone. The files the agent can change are back to how they were before the last request.",
                            bundle: .module)
        let messages = [session.didUndo ? undone : nil, session.lastError].compactMap { $0 }
            + (session.host?.notices ?? [])
            + [session.chat.persistError.map { String(localized: "Couldn't save the chat: \($0)", bundle: .module) }]
                .compactMap { $0 }
        if !messages.isEmpty {
            Section {
                ForEach(messages, id: \.self) { message in
                    Text(message).font(.footnote).foregroundStyle(.secondary) // l10n: AgentChatViewModel or AgentChatHost
                }
            }
        }
    }
}

private struct AgentRequestHeader: View {
    let number: Int
    let startedAt: Date?

    var body: some View {
        if let startedAt {
            Text("Request \(String(number)) · \(startedAt, format: .dateTime.hour().minute())", bundle: .module)
        } else {
            Text("Request \(String(number)) · Now", bundle: .module)
        }
    }
}

/// "Request 2 · Now" with the live turn, a clock that ticks each second and the cost so far. Stacks at large text sizes.
/// The ticking sits in its own leaf, so the second hand doesn't redraw the log.
public struct AgentLiveRequestHeader: View {
    let number: Int
    let turn: Int
    let costUSD: Double?
    /// Seconds the request has been going as of a date (`AgentRunner.activeSeconds(at:)`).
    let activeSeconds: (Date) -> Double

    public init(number: Int, turn: Int, costUSD: Double?, activeSeconds: @escaping (Date) -> Double) {
        self.number = number
        self.turn = turn
        self.costUSD = costUSD
        self.activeSeconds = activeSeconds
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { title; Spacer(minLength: 12); meta }
            VStack(alignment: .leading, spacing: 2) { title; meta }
        }
    }

    private var title: some View { Text("Request \(String(number)) · Now", bundle: .module) }

    private var meta: some View { AgentLiveMeta(turn: turn, costUSD: costUSD, activeSeconds: activeSeconds) }
}

private struct AgentLiveMeta: View {
    let turn: Int
    let costUSD: Double?
    let activeSeconds: (Date) -> Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func spoken(elapsed: String, cost: String?) -> String {
        guard let cost else { return String(localized: "Turn \(String(turn)), \(elapsed) elapsed", bundle: .module) }
        return String(localized: "Turn \(String(turn)), \(elapsed) elapsed, about \(cost)", bundle: .module)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = AgentFormat.elapsed(activeSeconds(context.date))
            let cost = costUSD.map { Pricing.format($0) }
            Text(verbatim: [String(localized: "Turn \(String(turn))", bundle: .module), elapsed, cost].compactMap { $0 }.joined(separator: " · "))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .accessibilityLabel(Text(verbatim: spoken(elapsed: elapsed, cost: cost)))
        }
    }
}

/// What the user asked.
public struct AgentPromptRow: View {
    let prompt: String

    public init(prompt: String) { self.prompt = prompt }

    public var body: some View {
        IconRow {
            Image(systemName: "person.crop.circle.fill").foregroundStyle(.tint)
        } content: {
            Text(verbatim: prompt).font(.body).textSelection(.enabled)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("You asked: \(prompt)", bundle: .module))
    }
}

/// A message the user added while the agent works, waiting for its next step. The × takes it back until it is delivered.
private struct AgentQueuedSteerRow: View {
    let note: QueuedNote
    let onWithdraw: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize { stacked } else { inline }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    private var icon: some View {
        Image(systemName: "person.crop.circle").foregroundStyle(.secondary).scaledIconColumn()
    }

    private var message: some View {
        Text(verbatim: note.text).font(.body).foregroundStyle(.secondary).textSelection(.enabled)
    }

    private var caption: some View {
        Text("Sends at the next step", bundle: .module).font(.footnote).foregroundStyle(.secondary)
    }

    /// The × at the trailing edge, a 44 pt target.
    private var inline: some View {
        HStack(alignment: .top, spacing: 12) {
            icon.padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) { message; caption }
            Spacer(minLength: 0)
            Button(action: onWithdraw) {
                Image(systemName: "xmark.circle.fill").font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove queued message", bundle: .module))
        }
    }

    /// At accessibility sizes a trailing × would leave the text a sliver: the message gets the full width and the
    /// button, with a label, goes under it.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) { icon.padding(.top, 2); message }
            caption
            Button(String(localized: "Remove", bundle: .module), systemImage: "xmark.circle", action: onWithdraw)
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Remove queued message", bundle: .module))
        }
    }
}

/// The notice and the Continue button under an interrupted request.
private struct AgentInterruptedRow: View {
    let onContinue: () -> Void

    var body: some View {
        IconRow {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath").foregroundStyle(.orange)
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Interrupted", bundle: .module).font(.subheadline.weight(.semibold))
                Text("The app closed before this request finished. Continue where it stopped, or type a new message to start over.",
                     bundle: .module)
                    .font(.footnote).foregroundStyle(.secondary)
                Button(String(localized: "Continue", bundle: .module), systemImage: "play.fill", action: onContinue)
                    .buttonStyle(.borderedProminent).controlSize(.regular)
            }
        }
        .padding(.vertical, 4)
    }
}

/// An earlier request's outcome: one line, plus the files it changed.
private struct AgentOutcomeRow: View {
    let outcome: AgentRequestOutcome
    let filesChanged: String?
    let onRetry: (() -> Void)?

    var body: some View {
        IconRow {
            Image(systemName: outcome.symbol).foregroundStyle(outcome.tone.color)
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                Text(outcome.title).font(.subheadline.weight(.semibold)) // l10n: AgentRequestOutcome
                if let filesChanged { AgentFilesLine(text: filesChanged) }
                if let onRetry { AgentRetryButton(action: onRetry) }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// The latest request's outcome, with what happens next: the app launch, Settings or New chat.
private struct AgentLatestOutcomeRow: View {
    let summary: AgentOutcomeSummary
    let filesChanged: String?
    let result: AgentChatResultLine?
    let onRetry: (() -> Void)?
    let onNewChat: (() -> Void)?
    let onOpenSettings: (() -> Void)?
    let onAddKey: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        IconRow {
            Image(systemName: summary.symbol).foregroundStyle(summary.tone.color)
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary.title).font(.subheadline.weight(.semibold)) // l10n: AgentOutcomeSummary
                Text(summary.message).font(.footnote).foregroundStyle(.secondary) // l10n: AgentOutcomeSummary
                if let filesChanged { AgentFilesLine(text: filesChanged) }
                if let result { AgentResultLineView(line: result) }
                if let onRetry { AgentRetryButton(action: onRetry) }
                switch summary.action {
                case .openSettings? where onOpenSettings != nil:
                    Button(String(localized: "Agent Settings", bundle: .module), systemImage: "key") { onOpenSettings?() }
                        .buttonStyle(.bordered).controlSize(.small)
                case .addKey?:
                    Button(String(localized: "Add an API key", bundle: .module), systemImage: "key", action: onAddKey)
                        .buttonStyle(.bordered).controlSize(.small)
                default:
                    EmptyView()
                }
                if let onNewChat {
                    newChatButton(onNewChat)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// A capsule turns into an oval blob around a wrapped title and breaks it mid-word: accessibility sizes get a
    /// full-width rounded rectangle, like Review's Fix these button.
    private func newChatButton(_ onNewChat: @escaping () -> Void) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        return Button(action: onNewChat) {
            Group {
                // Label's icon column is wide at accessibility sizes and squeezes the title until a word breaks.
                if isLarge {
                    HStack(spacing: 8) { Image(systemName: "square.and.pencil"); Text("New Chat", bundle: .module) }
                } else {
                    Label(String(localized: "New Chat", bundle: .module), systemImage: "square.and.pencil")
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: isLarge ? .infinity : nil)
        }
        .buttonStyle(.bordered).buttonBorderShape(isLarge ? .roundedRectangle : .automatic)
        .controlSize(isLarge ? .regular : .small)
    }
}

/// Resumes a failed request from where it stopped.
private struct AgentRetryButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(String(localized: "Retry", bundle: .module), systemImage: "arrow.clockwise").labelStyle(.titleAndIcon) }
            .buttonStyle(.borderedProminent).controlSize(.small)
            .accessibilityHint(Text("Resumes this request from where it stopped", bundle: .module))
    }
}

private struct AgentFilesLine: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize { stacked } else { inline }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Changed \(text)", bundle: .module))
    }

    private var inline: some View {
        Label {
            Text(text).font(.caption.monospaced()).foregroundStyle(.secondary) // l10n: AgentRequestDigest
                .lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: "doc.text").font(.caption).foregroundStyle(.secondary)
        }
        .labelStyle(.titleAndIcon)
    }

    /// The icon goes above the name and the name shrinks a little before it shortens, so a short file name like
    /// ContentView.swift shows in full.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: "doc.text").font(.caption).foregroundStyle(.secondary)
            Text(text).font(.caption.monospaced()).foregroundStyle(.secondary) // l10n: AgentRequestDigest
                .lineLimit(1).minimumScaleFactor(0.5).truncationMode(.middle)
        }
    }
}

/// A saved detail (API error, refusal category, last build errors), shown as-is.
private struct AgentDetailText: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.footnote.monospaced())
            .textSelection(.enabled)
            .lineLimit(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.tertiaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
