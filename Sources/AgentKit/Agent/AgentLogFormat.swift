/// The English formats of the on-disk run log (`AgentRunFiles`) and the developer screens. UI text has its own
/// catalog keys, one per sentence.
extension AgentFormat {
    public static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    /// "1.2k in · 340 out", plus "· N cached" (reads and writes) when the cache was used.
    public static func usage(_ usage: TokenUsage) -> String {
        var parts = ["\(tokens(usage.input)) in", "\(tokens(usage.output)) out"]
        let cached = usage.cacheRead + usage.cacheWrite
        if cached > 0 { parts.append("\(tokens(cached)) cached") }
        return parts.joined(separator: " · ")
    }
}
