import Foundation

/// File names collected in order, asked which earlier one `caseInsensitiveCompare` calls the same as a new one: what
/// `first(where:)` over an array finds, without comparing every ASCII name with every other.
///
/// Only ASCII names are looked up by key. Among them the comparison is exactly equality of the lowercased strings.
/// Outside ASCII no key is trustworthy (the comparison folds the Kelvin sign to `k` and `ß` to `ss`, and calls some
/// unrelated strings the same), so any pair with a non-ASCII name is compared directly, as before.
struct CaseInsensitiveNames {
    private var all: [String] = []
    /// Positions in `all`: the first ASCII name under each lowercased spelling, and every other name.
    private var ascii: [String: Int] = [:]
    private var others: [Int] = []

    init(_ names: [String] = []) {
        for name in names { insert(name) }
    }

    mutating func insert(_ name: String) {
        if Self.isASCII(name) {
            let key = name.lowercased()
            if ascii[key] == nil { ascii[key] = all.count }
        } else {
            others.append(all.count)
        }
        all.append(name)
    }

    /// The earliest name that is the same as `name` without case.
    func firstMatch(_ name: String) -> String? {
        func isSame(_ other: String) -> Bool { other.caseInsensitiveCompare(name) == .orderedSame }
        guard Self.isASCII(name) else { return all.first(where: isSame) }
        let keyed = ascii[name.lowercased()]
        let compared = others.first { isSame(all[$0]) }
        return [keyed, compared].compactMap { $0 }.min().map { all[$0] }
    }

    private static func isASCII(_ name: String) -> Bool { name.utf8.allSatisfy { $0 < 0x80 } }
}
