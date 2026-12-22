import AgentKit
import SwiftUI

// Small pieces shared by the agent screens (chat sheet, eval).

public struct AgentMetric: View {
    let value: String
    let caption: String
    var isAlert: Bool

    public init(value: String, caption: String, isAlert: Bool = false) {
        self.value = value
        self.caption = caption
        self.isAlert = isAlert
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value) // l10n: AgentMetric caller
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(isAlert ? Color.orange : .primary)
                .contentTransition(.numericText())
            Text(caption).font(.caption2).foregroundStyle(.secondary).lineLimit(1) // l10n: AgentMetric caller
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A small capsule naming the model, used on the prompt sheet, the eval and the chat.
public struct AgentModelBadge: View {
    let model: AgentModel?
    var showsChevron: Bool

    public init(model: AgentModel?, showsChevron: Bool = false) {
        self.model = model
        self.showsChevron = showsChevron
    }

    public static func name(_ model: AgentModel?) -> String { model?.displayName
        ?? String(localized: "Choose a model", bundle: .module) }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").imageScale(.small)
            Text(Self.name(model)) // l10n: AgentModelBadge
            if showsChevron { Image(systemName: "chevron.up.chevron.down").imageScale(.small) }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(.tint.opacity(0.12), in: Capsule())
    }
}

/// What became of the build a request made, from the host (`AgentChatHost.resultLine(forRequest:)`).
struct AgentResultLineView: View {
    let line: AgentChatResultLine

    var body: some View {
        if line.isInProgress {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(line.text).font(.subheadline).foregroundStyle(.secondary) // l10n: AgentChatHost
            }
        } else {
            Label { Text(line.text) } icon: { Image(systemName: line.systemImage).foregroundStyle(line.tone.color) } // l10n: AgentChatHost
                .font(.subheadline)
                .foregroundStyle(line.tone == .neutral ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        }
    }
}

extension AgentChatResultLine.Tone {
    /// Green, orange and red keep their meaning; neutral follows the text.
    var color: Color {
        switch self {
        case .neutral: .secondary
        case .success: .green
        case .warning: .orange
        case .failure: .red
        }
    }
}

struct AgentDiagnosticRow: View {
    let diagnostic: Diagnostic

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: diagnostic.severity.symbol).foregroundStyle(diagnostic.severity.color).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: diagnostic.message).font(.footnote.monospaced()).textSelection(.enabled)
                Text(verbatim: AgentFormat.location(diagnostic)).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A small spinner that lines up with the first line of text in a `.firstTextBaseline` stack.
/// A `ProgressView` has no text baseline, so it borrows one from a hidden line of text in `font`.
struct BaselineSpinner: View {
    var font: Font = .body

    var body: some View {
        Text(verbatim: "A").font(font).hidden().overlay { ProgressView().controlSize(.small) }
    }
}

extension Diagnostic.Severity {
    var symbol: String {
        switch self {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .error: .red
        case .warning: .orange
        }
    }
}
