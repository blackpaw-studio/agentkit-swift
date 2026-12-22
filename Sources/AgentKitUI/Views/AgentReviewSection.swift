import AgentKit
import SwiftUI

/// The review part of a finished request's card: the Review button, the findings of the latest review (each can be
/// deselected), its cost, and Fix these. One list row.
struct AgentReviewSection: View {
    let request: AgentRequestSummary
    let state: AgentReviewButtonState
    let error: String?
    let onReview: () -> Void
    let onCancel: () -> Void
    let onFix: (Set<Int>) -> Void

    /// Findings the user switched off before Fix these. Reset when a new review replaces the old one (see `.id` below).
    @State private var deselected: Set<Int> = []
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// A capsule turns into an oval blob around wrapped titles; accessibility sizes get the system rounded rectangle.
    private var wideButtonShape: ButtonBorderShape { dynamicTypeSize.isAccessibilitySize ? .roundedRectangle : .automatic }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if state == .running {
                Text("Reading the changes with fresh eyes…", bundle: .module).font(.footnote).foregroundStyle(.secondary)
            }
            if let error { errorRow(error) }
            if let review = request.review { findings(of: review) }
        }
        .padding(.vertical, 4)
        .id(request.review?.reviewedAt)
    }

    // MARK: Header

    private var header: some View {
        // ViewThatFits can't reject the side-by-side layout at accessibility sizes (wrapping text "fits" any width),
        // so those sizes stack title and full-width buttons explicitly.
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { title; controls }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) { title; Spacer(minLength: 8); controls }
                    VStack(alignment: .leading, spacing: 8) { title; HStack(spacing: 12) { controls } }
                }
            }
        }
    }

    private var title: some View { Label(String(localized: "Review", bundle: .module), systemImage: "checklist").font(.subheadline.weight(.semibold)) }

    @ViewBuilder private var controls: some View {
        switch state {
        case .running:
            ProgressView().controlSize(.small)
            headerButton(String(localized: "Cancel", bundle: .module), action: onCancel)
        case .review:
            headerButton(String(localized: "Review", bundle: .module), systemImage: "magnifyingglass", action: onReview)
                .accessibilityHint(Text("Has a fresh reviewer check this request's changes for bugs", bundle: .module))
        case .reviewAgain:
            headerButton(String(localized: "Review again", bundle: .module), systemImage: "arrow.clockwise", action: onReview)
        case .hidden:
            EmptyView()
        }
    }

    /// The header's secondary action: compact beside the title, full width and regular size at accessibility sizes.
    private func headerButton(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage { Label(title, systemImage: systemImage).labelStyle(.titleAndIcon) } else { Text(title) } // l10n: headerButton caller
            }
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil)
        }
        .buttonStyle(.bordered).buttonBorderShape(wideButtonShape)
        .controlSize(dynamicTypeSize.isAccessibilitySize ? .regular : .small)
    }

    private func errorRow(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red) // l10n: AgentChatViewModel
            if state != .running && state != .hidden {
                Button(String(localized: "Retry", bundle: .module), systemImage: "arrow.clockwise", action: onReview).buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
    }

    // MARK: Findings

    @ViewBuilder private func findings(of review: AgentReview) -> some View {
        if review.findings.isEmpty {
            Label(String(localized: "No problems found", bundle: .module), systemImage: "checkmark.seal.fill").font(.subheadline).foregroundStyle(.green)
        } else {
            ForEach(Array(review.findings.enumerated()), id: \.offset) { position, finding in
                FindingRow(finding: finding, isSelected: !deselected.contains(position)) { toggle(position) }
            }
        }
        Text(cost(of: review)).font(.caption).foregroundStyle(.secondary).monospacedDigit() // l10n: cost(of:)
        if state == .reviewAgain, !review.findings.isEmpty {
            let selected = Set(review.findings.indices).subtracting(deselected)
            Button { onFix(selected) } label: {
                Label(selected.isEmpty ? String(localized: "Fix these", bundle: .module)
                    : String(localized: "Fix these (\(selected.count))", bundle: .module), systemImage: "wrench.and.screwdriver")
                    .labelStyle(.titleAndIcon)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(wideButtonShape).controlSize(.large)
            .disabled(selected.isEmpty)
            .accessibilityHint(Text("Asks the agent to fix the selected problems", bundle: .module))
        }
    }

    private func toggle(_ position: Int) {
        if deselected.contains(position) { deselected.remove(position) } else { deselected.insert(position) }
    }

    private func cost(of review: AgentReview) -> String {
        let name = ModelMetadataTable.resolve(provider: .anthropic, id: review.model).displayName
        let tokens = AgentFormat.tokens(review.usage.input + review.usage.cacheRead + review.usage.cacheWrite + review.usage.output)
        return String(localized: "\(name) · \(tokens) tokens · \(Pricing.format(review.costUSD))", bundle: .module)
    }
}

private struct FindingRow: View {
    let finding: ReviewFinding
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(severity) // l10n: severity
                           
                            .font(.caption.weight(.semibold)).foregroundStyle(color)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(color.opacity(0.15), in: Capsule())
                        Text(verbatim: location).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Text(verbatim: finding.problem).font(.subheadline).foregroundStyle(.primary)
                    Text("Fix: \(finding.fix)", bundle: .module).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isSelected ? String(localized: "Selected", bundle: .module)
            : String(localized: "Not selected", bundle: .module))
        .accessibilityHint(isSelected ? String(localized: "Double tap to leave out of Fix these", bundle: .module)
            : String(localized: "Double tap to include in Fix these", bundle: .module))
    }

    private var location: String { finding.line.map { "\(finding.file):\($0)" } ?? finding.file }

    private var severity: String {
        switch finding.severity {
        case .high: String(localized: "High", bundle: .module)
        case .medium: String(localized: "Medium", bundle: .module)
        case .low: String(localized: "Low", bundle: .module)
        }
    }

    private var color: Color {
        switch finding.severity {
        case .high: .red
        case .medium: .orange
        case .low: .secondary
        }
    }
}
