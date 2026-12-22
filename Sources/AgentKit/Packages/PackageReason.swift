import Foundation

/// The reasons a package can't be used that travel as English `String`s (manifest limitations, the resolver's own),
/// and their text for the user. Reasons built where a rejection is made carry their own translation.
enum PackageReason {
    private static let resourceRulePrefix = "it uses the resource rule ."
    private static let resourceRuleSuffix = ", which isn't supported (only .process and .copy)"

    static func userText(_ english: String) -> String {
        text(english)?.string(for: .user) ?? english
    }

    private static func text(_ english: String) -> LocalizedStringResource? {
        switch english {
        case "it is a local path dependency, which isn't supported":
            LocalizedStringResource("it is a local path dependency, which isn't supported", bundle: .module)
        case "it uses a package registry, which isn't supported":
            LocalizedStringResource("it uses a package registry, which isn't supported", bundle: .module)
        case "it needs a branch, and only released versions are supported":
            LocalizedStringResource("it needs a branch, and only released versions are supported", bundle: .module)
        case "it needs a revision, and only released versions are supported":
            LocalizedStringResource("it needs a revision, and only released versions are supported", bundle: .module)
        case "it uses a localized resource rule (.process with localization:), which isn't supported":
            LocalizedStringResource("it uses a localized resource rule (.process with localization:), which isn't supported",
                                    bundle: .module)
        case "it uses unsafeFlags": LocalizedStringResource("it uses unsafeFlags", bundle: .module)
        case "it uses C++ interoperability": LocalizedStringResource("it uses C++ interoperability", bundle: .module)
        case "it has no library products": LocalizedStringResource("it has no library products", bundle: .module)
        case "it isn't a library product": LocalizedStringResource("it isn't a library product", bundle: .module)
        default: resourceRule(english)
        }
    }

    private static func resourceRule(_ english: String) -> LocalizedStringResource? {
        guard english.hasPrefix(resourceRulePrefix), english.hasSuffix(resourceRuleSuffix) else { return nil }
        let rule = String(english.dropFirst(resourceRulePrefix.count).dropLast(resourceRuleSuffix.count))
        return LocalizedStringResource("it uses the resource rule .\(rule), which isn't supported (only .process and .copy)",
                                       bundle: .module)
    }
}
