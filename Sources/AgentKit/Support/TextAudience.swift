import Foundation

/// Who reads a piece of text: the person, in their language, or the model, always in English.
public enum TextAudience: Sendable { case user, model }

extension LocalizedStringResource {
    /// The text for `audience`. `.model` looks the key up in English whatever the UI language is.
    public func string(for audience: TextAudience) -> String {
        guard audience == .model else { return String(localized: self) }
        var english = self
        // The resource's locale picks the table; `String(localized:locale:)` would only change formatting.
        english.locale = Locale(identifier: "en")
        return String(localized: english)
    }
}

/// An error whose message reaches both the user and the model. Conformers build the message for the audience they are
/// given, and pass it on to any error nested in them; `errorDescription` is the user's text.
public protocol AudienceDescribing: LocalizedError {
    func description(for audience: TextAudience) -> String
}

extension AudienceDescribing {
    public var errorDescription: String? { description(for: .user) }
}

extension Error {
    /// The error's text for `audience`. Errors that aren't `AudienceDescribing` have only one: `localizedDescription`.
    public func message(for audience: TextAudience) -> String {
        (self as? any AudienceDescribing)?.description(for: audience) ?? localizedDescription
    }
}
