import Foundation

/// The short status a Settings row shows on its trailing side: text, a tone, and an optional icon so colour never
/// carries meaning alone. Pure: every state of every row maps here.
public struct RowStatus: Equatable, Sendable {
    public enum Tone: Equatable, Sendable { case secondary, critical, warning }

    public let text: String
    public let tone: Tone
    /// An SF Symbol shown beside the text. Always set for `.critical` and `.warning`.
    public let symbol: String?
    /// Shows a spinner beside the text.
    public let isBusy: Bool

    public init(text: String, tone: Tone = .secondary, symbol: String? = nil, isBusy: Bool = false) {
        self.text = text; self.tone = tone; self.symbol = symbol; self.isBusy = isBusy
    }

    static let warningSymbol = "exclamationmark.triangle.fill"

    static let addKey = RowStatus(text: String(localized: "Add Key", bundle: .module))
    static let rejected = RowStatus(text: String(localized: "Key Rejected", bundle: .module), tone: .critical, symbol: "xmark.octagon.fill")
    static let checking = RowStatus(text: String(localized: "Checking…", bundle: .module), isBusy: true)
    static let checkFailed = RowStatus(text: String(localized: "Check Failed", bundle: .module), tone: .warning, symbol: warningSymbol)

    static func models(_ count: Int) -> String { String(localized: "\(count) models", bundle: .module) }

    /// A built-in provider's row, from its key and list state.
    public static func provider(_ status: ProvidersSettingsModel.Status) -> RowStatus {
        switch status {
        case .noKey: .addKey
        case .unchecked: RowStatus(text: String(localized: "Not Checked", bundle: .module))
        case .checking: .checking
        case .valid(let count, _): RowStatus(text: count == 0 ? String(localized: "Ready", bundle: .module, comment: "Status of a settings row") : models(count))
        case .invalid: .rejected
        case .failed: .checkFailed
        case .offline(let count, _, _): RowStatus(text: String(localized: "\(count) models, offline", bundle: .module))
        }
    }

    /// Anthropic's row. Its check returns no model count, so a good key reads "Ready".
    public static func anthropic(hasKey: Bool, testState: KeyTestState) -> RowStatus {
        guard hasKey else { return .addKey }
        switch testState {
        case .idle: return RowStatus(text: String(localized: "Not Checked", bundle: .module))
        case .testing: return .checking
        case .valid: return RowStatus(text: String(localized: "Ready", bundle: .module, comment: "Status of a settings row"))
        case .invalid: return .rejected
        case .failed: return .checkFailed
        }
    }

    /// The custom server's row; nil when none is configured. "Needs Attention" when the saved settings no longer
    /// validate, otherwise the same rows as a built-in provider.
    public static func customServer(config: CustomEndpointConfig?, status: ProvidersSettingsModel.Status) -> RowStatus? {
        guard let config else { return nil }
        guard case .success = CustomEndpointDraft(config).validated() else {
            return RowStatus(text: String(localized: "Needs Attention", bundle: .module), tone: .warning, symbol: warningSymbol)
        }
        return provider(status)
    }

    /// `isOff`: the app doesn't let the AI search now, whatever key there is.
    public static func webSearch(hasKey: Bool, isOff: Bool = false) -> RowStatus {
        isOff ? RowStatus(text: String(localized: "Off", bundle: .module, comment: "A feature is switched off"))
              : hasKey ? RowStatus(text: String(localized: "On", bundle: .module, comment: "A feature is switched on")) : .addKey
    }

    public static func signing(hasCertificate: Bool, isRuntimeInstalled: Bool) -> RowStatus {
        hasCertificate && isRuntimeInstalled
            ? RowStatus(text: String(localized: "Ready", bundle: .module, comment: "Status of a settings row"))
            : RowStatus(text: String(localized: "Needs Setup", bundle: .module), tone: .warning, symbol: warningSymbol)
    }
}
