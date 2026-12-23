import Foundation

/// One pass over Swift source's UTF-8, looking for `@main` outside comments and string literals. Every delimiter is
/// ASCII, and no byte of a multi-byte scalar is, so bytes can be compared without decoding. Each `skip` function takes
/// the offset where its construct starts and returns the offset to carry on from.
struct MainAttributeScan {
    let bytes: UnsafeBufferPointer<UInt8>

    private static let identifierCharacters = CharacterSet.alphanumerics

    func findsMain() -> Bool {
        var i = 0
        while i < bytes.count {
            switch bytes[i] {
            case UInt8(ascii: "/") where has("/", at: i + 1): i = skipLineComment(from: i)
            case UInt8(ascii: "/") where has("*", at: i + 1): i = skipBlockComment(from: i)
            case UInt8(ascii: "#"), UInt8(ascii: "\""): i = skipStringLiteral(from: i)
            case UInt8(ascii: "@") where isMainAttribute(at: i): return true
            default: i += 1
            }
        }
        return false
    }

    private func has(_ character: Unicode.Scalar, at i: Int) -> Bool {
        i < bytes.count && bytes[i] == UInt8(ascii: character)
    }

    private func skipLineComment(from start: Int) -> Int {
        var i = start
        while i < bytes.count, !has("\n", at: i) { i += 1 }
        return i
    }

    private func skipBlockComment(from start: Int) -> Int {
        var i = start
        var depth = 0
        repeat {
            if has("/", at: i), has("*", at: i + 1) {
                depth += 1
                i += 2
            } else if has("*", at: i), has("/", at: i + 1) {
                depth -= 1
                i += 2
            } else {
                i += 1
            }
        } while depth > 0 && i < bytes.count
        return i
    }

    /// Also takes a run of `#` that opens no string, returning the offset just past it.
    private func skipStringLiteral(from start: Int) -> Int {
        var i = start
        while has("#", at: i) { i += 1 }
        let hashes = i - start
        guard has("\"", at: i) else { return i }
        let quotes = has("\"", at: i + 1) && has("\"", at: i + 2) ? 3 : 1
        i += quotes
        while i < bytes.count, !closes(at: i, quotes: quotes, hashes: hashes) {
            if hashes == 0, has("\\", at: i) {
                i += 2
                continue
            }
            if quotes == 1, has("\n", at: i) { break }
            i += 1
        }
        // A single-line string cut off by a line end still passes over as many characters as its closer is long.
        return offset(skipping: quotes + hashes, from: i)
    }

    /// Looks at the `#`s only after finding the quotes, so each run of them is counted from one offset, not from all.
    private func closes(at i: Int, quotes: Int, hashes: Int) -> Bool {
        for quote in i..<i + quotes where !has("\"", at: quote) { return false }
        let firstHash = i + quotes
        var found = 0
        while found < hashes, has("#", at: firstHash + found) { found += 1 }
        return found == hashes
    }

    private func offset(skipping scalars: Int, from start: Int) -> Int {
        var i = start
        var remaining = scalars
        while remaining > 0, i < bytes.count {
            i += 1
            while i < bytes.count, isContinuation(bytes[i]) { i += 1 }
            remaining -= 1
        }
        return i
    }

    /// Whether `@main` starts at `i` and isn't part of a longer identifier on either side.
    private func isMainAttribute(at i: Int) -> Bool {
        let end = i + 5
        guard end <= bytes.count, has("m", at: i + 1), has("a", at: i + 2), has("i", at: i + 3), has("n", at: i + 4)
        else { return false }
        if end < bytes.count, isIdentifier(scalarAt: end) { return false }
        guard i > 0 else { return true }
        var previous = i - 1
        while previous > 0, isContinuation(bytes[previous]) { previous -= 1 }
        return !isIdentifier(scalarAt: previous)
    }

    private func isContinuation(_ byte: UInt8) -> Bool { byte & 0xC0 == 0x80 }

    private func isIdentifier(scalarAt i: Int) -> Bool {
        let encoded = bytes[i..<offset(skipping: 1, from: i)]
        guard let scalar = String(decoding: encoded, as: UTF8.self).unicodeScalars.first else { return false }
        return scalar == "_" || Self.identifierCharacters.contains(scalar)
    }
}
