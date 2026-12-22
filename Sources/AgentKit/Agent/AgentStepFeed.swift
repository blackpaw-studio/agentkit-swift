import Foundation

/// One step of a run as the feed keeps it: what the agent asked for and how it went.
public struct AgentStepLine: Codable, Equatable, Sendable {
    public let step: AgentRunStep
    public let status: AgentStepStatus
    public init(step: AgentRunStep, status: AgentStepStatus) { self.step = step; self.status = status }
}

/// A sub-line under a run row: "Tapped Add", or "Tapped Add — not found" when the step didn't work.
public struct AgentStepSubLine: Equatable, Sendable {
    public let text: String
    public let isProblem: Bool
    public init(text: String, isProblem: Bool) { self.text = text; self.isProblem = isProblem }
}

/// The copy for a run row's steps and notes (P-11).
public enum AgentStepFeed {
    public static let maxThumbnails = 3
    /// Typed text longer than this is cut, so the line stays one line.
    static let maxTypedChars = 24
    /// A memory peak below this isn't worth a note.
    static let peakNoteBytes = 100 * 1_048_576

    static func lines(_ steps: [AgentStepLine]) -> [AgentStepSubLine] {
        let ran = steps.prefix { $0.status != .notRun }
        let skipped = steps.count - ran.count
        let done = ran.map { line in
            guard let problem = problem(line.status) else { return AgentStepSubLine(text: text(line.step), isProblem: false) }
            return AgentStepSubLine(text: "\(text(line.step)) \u{2014} \(problem)", isProblem: true)
        }
        guard skipped > 0 else { return done }
        return done + [AgentStepSubLine(text: String(localized: "Skipped \(skipped) steps", bundle: .module), isProblem: true)]
    }

    static func notes(hangMs: Int?, peakBytes: Int?) -> [String] {
        var notes: [String] = []
        if let hangMs { notes.append(String(localized: "Hang \(String(format: "%.1f", Double(hangMs) / 1000)) s", bundle: .module)) }
        if let peakBytes, peakBytes >= peakNoteBytes { notes.append(String(localized: "Peak \(String(peakBytes / 1_048_576)) MB", bundle: .module, comment: "Peak memory use")) }
        return notes
    }

    static func text(_ step: AgentRunStep) -> String {
        switch step {
        case .tap(_, let label): String(localized: "Tapped \(label)", bundle: .module)
        case .scroll(_, _, .up): String(localized: "Scrolled up", bundle: .module)
        case .scroll(_, _, .down): String(localized: "Scrolled down", bundle: .module)
        case .type(_, let label, let text, _):
            label.map { String(localized: "Typed “\(cut(text))” in \($0)", bundle: .module) }
                ?? String(localized: "Typed “\(cut(text))”", bundle: .module)
        case .back: String(localized: "Went back", bundle: .module)
        case .wait(let ms): String(localized: "Waited \(String(format: "%.1f", Double(ms) / 1000)) s", bundle: .module)
        case .shot: String(localized: "Took a screenshot", bundle: .module)
        }
    }

    private static func cut(_ text: String) -> String {
        text.count > maxTypedChars ? String(text.prefix(maxTypedChars)) + "\u{2026}" : text
    }

    private static func problem(_ status: AgentStepStatus) -> String? {
        switch status {
        case .ok: nil
        case .stale: String(localized: "label changed", bundle: .module, comment: "Why a step failed")
        case .notFound: String(localized: "not found", bundle: .module, comment: "Why a step failed")
        case .noEffect: String(localized: "no change", bundle: .module, comment: "Why a step failed")
        case .timeout, .noAnswer, .notRun: String(localized: "no answer", bundle: .module, comment: "Why a step failed")
        }
    }
}
