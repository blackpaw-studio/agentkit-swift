import Foundation

/// Why a checkpoint was taken: before an agent request, by the user, or automatically before a restore.
public enum CheckpointKind: String, Codable, CaseIterable, Sendable {
    case agent, manual, beforeRestore
}

/// `meta.json` inside a checkpoint.
public struct CheckpointMeta: Codable, Equatable, Sendable {
    public let date: Date
    public let kind: CheckpointKind
    /// The request's prompt excerpt, a name the user typed, or "Before restoring '…'". At most `Checkpoint.maxLabel` characters.
    public let label: String
    public init(date: Date, kind: CheckpointKind, label: String) { self.date = date; self.kind = kind; self.label = label }
}

public struct Checkpoint: Equatable, Identifiable, Sendable {
    public static let maxLabel = 60
    public let id: Int
    public let meta: CheckpointMeta
    public init(id: Int, meta: CheckpointMeta) { self.id = id; self.meta = meta }

    /// The label, or a plain name for a checkpoint that has none (older ones, and requests with no prompt).
    public var title: String { title(for: .user) }

    public func title(for audience: TextAudience) -> String {
        guard meta.label.isEmpty else {
            return audience == .user && meta.kind == .beforeRestore ? Self.translatedRestoreLabel(meta.label) : meta.label
        }
        let text = switch meta.kind {
        case .agent: LocalizedStringResource("Before an agent request", bundle: .module)
        case .manual: LocalizedStringResource("Checkpoint", bundle: .module, comment: "Name of a checkpoint the user saved")
        case .beforeRestore: LocalizedStringResource("Before a restore", bundle: .module)
        }
        return text.string(for: audience)
    }

    private static let restorePrefix = "Before restoring '"

    /// The label stored for the checkpoint a restore takes first. Stored in English, since it also reaches the model.
    static func restoreLabel(_ title: String) -> String { "\(restorePrefix)\(title)'" }

    /// A stored restore label as the user reads it. One that was cut to `maxLabel` is shown as stored.
    private static func translatedRestoreLabel(_ label: String) -> String {
        guard label.hasPrefix(restorePrefix), label.hasSuffix("'"), label.count > restorePrefix.count else { return label }
        let title = String(label.dropFirst(restorePrefix.count).dropLast())
        return LocalizedStringResource("Before restoring '\(title)'", bundle: .module).string(for: .user)
    }

    /// One line, trimmed and cut to `maxLabel` characters.
    static func clean(_ label: String) -> String {
        let oneLine = label.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(oneLine.prefix(maxLabel))
    }
}

public struct RestoreResult: Equatable, Sendable {
    /// The restored checkpoint's title.
    public let label: String
    /// The same title in English, for the note to the model.
    let modelLabel: String
    /// The restored `fileOrder`.
    public let order: [String]
    /// The checkpoint taken first so the restore can be undone; nil for Undo, which takes none.
    public let beforeRestoreID: Int?
}
