import Foundation
import Testing

/// `docs/agentkitbuild-key-map.tsv` is how translations made under the old keys are carried over: in a translation, each
/// "Appwright" becomes the next position in `app_arg`, and each old placeholder moves as `arg_map` says.
@Suite struct KeyMapTests {
    private struct Row {
        let old: String, new: String
        let appArguments: [Int]
        let moves: [Int: Int]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private static func rows() throws -> [Row] {
        let map = try String(contentsOf: root.appendingPathComponent("docs/agentkitbuild-key-map.tsv"), encoding: .utf8)
        return map.split(separator: "\n").dropFirst().compactMap { line in
            let fields = line.components(separatedBy: "\t").map {
                $0.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
            }
            guard fields.count == 5, fields[4] == "parameterized" else { return nil }
            let moves = fields[3].split(separator: ",").map { $0.split(separator: ">").compactMap { Int($0) } }
            return Row(old: fields[0], new: fields[1], appArguments: fields[2].split(separator: ",").compactMap { Int($0) },
                       moves: Dictionary(uniqueKeysWithValues: moves.map { ($0[0], $0[1]) }))
        }
    }

    /// `key` with its placeholders numbered from 1, as a translation writes them.
    private static func positional(_ key: String) -> String {
        let parts = key.components(separatedBy: "%@")
        return parts.dropFirst().enumerated().reduce(parts[0]) { "\($0)%\($1.offset + 1)$@\($1.element)" }
    }

    /// What carrying a translation over does, here to the English.
    private static func carried(_ row: Row) -> String {
        let moved = row.moves.reduce(positional(row.old)) {
            $0.replacingOccurrences(of: "%\($1.key)$@", with: "%\($1.value)$~")
        }.replacingOccurrences(of: "$~", with: "$@")
        let parts = moved.components(separatedBy: "Appwright")
        return zip(row.appArguments, parts.dropFirst()).reduce(parts[0]) { "\($0)%\($1.0)$@\($1.1)" }
    }

    @Test func everyRowTurnsTheOldEnglishIntoTheNewKey() throws {
        let rows = try Self.rows()
        #expect(rows.count == 14)
        for row in rows {
            #expect(row.old.components(separatedBy: "Appwright").count - 1 == row.appArguments.count, "\(row.old)")
            #expect(Self.carried(row) == Self.positional(row.new), "\(row.old)")
        }
    }

    @Test func theCatalogHasTheNewKeysAndNotTheOld() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Sources/AgentKitBuild/Resources/Localizable.xcstrings"))
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let keys = Set(try #require(catalog["strings"] as? [String: Any]).keys)
        for row in try Self.rows() {
            #expect(keys.contains(row.new), "\(row.new)")
            #expect(!keys.contains(row.old), "\(row.old)")
        }
    }
}
