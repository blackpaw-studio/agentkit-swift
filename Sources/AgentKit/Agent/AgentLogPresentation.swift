import Foundation

/// Short, deterministic number formats for the agent screens (no locale: these sit next to code and logs).
public enum AgentFormat {
    public static func tokens(_ count: Int) -> String {
        if count < 1_000 { return "\(count)" }
        if count < 10_000 { return oneDecimal(Double(count) / 1_000) + "k" }
        let thousands = Int((Double(count) / 1_000).rounded())
        if thousands < 1_000 { return "\(thousands)k" }
        return oneDecimal(Double(count) / 1_000_000) + "M"
    }

    public static func bytes(_ count: Int) -> String {
        if count < 1_000 { return String(localized: "\(count) bytes", bundle: .module) }
        if count < 10_000 { return oneDecimal(Double(count) / 1_000) + " KB" }
        if count < 1_000_000 { return "\(Int((Double(count) / 1_000).rounded())) KB" }
        return oneDecimal(Double(count) / 1_000_000) + " MB"
    }

    public static func location(_ d: Diagnostic) -> String {
        guard let file = d.file else { return "<unknown>" }
        return "\(file):\(d.line):\(d.column)"
    }

    /// "38s", "1m 12s".
    public static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return total < 60
            ? String(localized: "\(String(total))s", bundle: .module)
            : String(localized: "\(String(total / 60))m \(String(total % 60))s", bundle: .module)
    }

    /// `text` with an invisible zero-width space between the characters of every token longer than `maxUnbroken`, so
    /// a long identifier or path wraps by character instead of being hyphenated at large text sizes. Nothing visible
    /// changes; use the original text for accessibility labels and copying.
    public static func breakable(_ text: String, maxUnbroken: Int = 8) -> String {
        let zeroWidthSpace = "\u{200B}"
        var result = ""
        var token = ""
        func flush() {
            result += token.count > maxUnbroken ? token.map(String.init).joined(separator: zeroWidthSpace) : token
            token = ""
        }
        for character in text {
            if character.isWhitespace { flush(); result.append(character) } else { token.append(character) }
        }
        flush()
        return result
    }

    /// "0:59", "1:02", "1:00:05": the ticking clock of a live request.
    public static func elapsed(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        let (hours, minutes, secs) = (total / 3_600, total % 3_600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    /// One decimal, rounded half away from zero, without a trailing ".0".
    private static func oneDecimal(_ value: Double) -> String {
        let tenths = (value * 10).rounded(.toNearestOrAwayFromZero)
        return tenths.truncatingRemainder(dividingBy: 10) == 0 ? "\(Int(tenths / 10))" : String(format: "%.1f", tenths / 10)
    }
}

/// What a write changed, for the file card.
public struct AgentFileChange: Equatable, Sendable {
    public let added: Int
    public let removed: Int
    public let bytes: Int
    /// The first changed lines, if this process saw the write; empty for a reopened thread.
    public let hunk: [DiffLine]
    public init(added: Int, removed: Int, bytes: Int, hunk: [DiffLine] = []) {
        self.added = added; self.removed = removed; self.bytes = bytes; self.hunk = hunk
    }
}

/// A failed build's first errors, and whether a later build fixed it.
public struct AgentBuildFailure: Equatable, Sendable {
    public let errorCount: Int
    public let errors: [AgentBuildError]
    public let isFixed: Bool
    public init(errorCount: Int, errors: [AgentBuildError], isFixed: Bool) {
        self.errorCount = errorCount; self.errors = errors; self.isFixed = isFixed
    }
}

/// One scannable line of the live run log.
public struct AgentLogRow: Identifiable, Equatable, Sendable {
    public enum Tone: Equatable, Sendable { case neutral, accent, success, failure, warning, muted }

    /// The id of the log entry the row stands for, so rows keep their identity as the log grows.
    public let id: Int
    public let symbol: String
    public let tone: Tone
    public let title: String
    /// Shown in a monospaced font after the title.
    public let fileName: String?
    /// Trailing secondary text: a size, an error count, a turn's tokens.
    public let detail: String?
    /// A second line under the title (a tool error's text).
    public let message: String?
    public let isPending: Bool
    public let isTurnHeader: Bool
    /// Set for a write that recorded line counts; nil rows (older threads) draw the plain line.
    public var fileChange: AgentFileChange?
    /// Set for a failed build that recorded its errors; nil rows (older threads) draw the plain line.
    public var buildFailure: AgentBuildFailure?
    /// Set for a run whose screenshot reached the model: the feed shows its thumbnail. Nil for a blank or missing one.
    public var screenshot: ScreenshotRef?
    /// P-11: a run's steps as sub-lines ("Tapped Add"), its notes ("Hang 2.4 s") and every picture it sent.
    public var stepLines: [AgentStepSubLine] = []
    /// A message the user added mid-run: drawn like the request's own prompt, with its full text.
    public var isUserMessage = false
    public var notes: [String] = []
    public var screenshots: [ScreenshotRef] = []

    init(id: Int, symbol: String, tone: Tone, title: String, fileName: String? = nil, detail: String? = nil,
         message: String? = nil, isPending: Bool = false, isTurnHeader: Bool = false,
         fileChange: AgentFileChange? = nil, buildFailure: AgentBuildFailure? = nil, screenshot: ScreenshotRef? = nil) {
        self.fileChange = fileChange; self.buildFailure = buildFailure; self.screenshot = screenshot
        self.id = id; self.symbol = symbol; self.tone = tone; self.title = title; self.fileName = fileName
        self.detail = detail; self.message = message; self.isPending = isPending; self.isTurnHeader = isTurnHeader
    }
}

/// Turns the runner's log into rows: a tool call is folded into the entry that reports its effect, and the last
/// call shows as in progress while its tool is running.
public enum AgentLogPresentation {
    /// `hunks` are the runner's in-memory mini diffs by log entry ID.
    public static func rows(from log: [AgentLogEntry], phase: AgentRunner.Phase,
                            hunks: [Int: [DiffLine]] = [:]) -> [AgentLogRow] {
        let fixed = AgentBuildFold.resolvedFailures(in: log)
        return log.indices.compactMap { index in
            let next = log.indices.contains(index + 1) ? log[index + 1].kind : nil
            let isLast = index == log.count - 1
            var row = row(for: log[index], next: next, isRunning: isLast && isToolRunning(phase))
            if var enriched = row {
                enrich(&enriched, kind: log[index].kind, hunk: hunks[log[index].id] ?? [],
                       isFixed: fixed.contains(log[index].id))
                row = enriched
            }
            return row
        }
    }

    private static func enrich(_ row: inout AgentLogRow, kind: AgentLogEntry.Kind, hunk: [DiffLine], isFixed: Bool) {
        switch kind {
        case .fileWritten(_, let bytes, let added?, let removed?):
            row.fileChange = AgentFileChange(added: added, removed: removed, bytes: bytes, hunk: hunk)
        case .build(false, let count, let errors?) where !errors.isEmpty:
            row.buildFailure = AgentBuildFailure(errorCount: count, errors: errors, isFixed: isFixed)
        default: break
        }
    }

    private static func isToolRunning(_ phase: AgentRunner.Phase) -> Bool {
        switch phase {
        case .tool, .building: true
        default: false
        }
    }

    private static func row(for entry: AgentLogEntry, next: AgentLogEntry.Kind?, isRunning: Bool) -> AgentLogRow? {
        let id = entry.id
        switch entry.kind {
        case .toolCall(let name, let target):
            if let next, reportsEffect(next, of: name) { return nil }
            return callRow(id: id, name: name, target: target, isRunning: isRunning)
        case .fileWritten(let name, let bytes, _, _):
            return AgentLogRow(id: id, symbol: "square.and.pencil", tone: .accent, title: String(localized: "Wrote", bundle: .module, comment: "Run log: the agent wrote a file; the file name follows"), fileName: name,
                               detail: AgentFormat.bytes(bytes))
        case .fileDeleted(let name), .assetDeleted(let name):
            return AgentLogRow(id: id, symbol: "trash", tone: .neutral,
                               title: String(localized: "Deleted", bundle: .module, comment: "Run log: the agent deleted a file; the file name follows"), fileName: name)
        case .build(true, _, _):
            return AgentLogRow(id: id, symbol: "checkmark.circle.fill", tone: .success, title: String(localized: "Build succeeded", bundle: .module))
        case .build(false, let errors, _):
            return AgentLogRow(id: id, symbol: "xmark.circle.fill", tone: .failure, title: String(localized: "Build failed", bundle: .module),
                               detail: errors > 0 ? String(localized: "\(errors) errors", bundle: .module) : nil)
        case .assetWritten(let name, let bytes, _, _):
            return AgentLogRow(id: id, symbol: "doc.badge.plus", tone: .accent,
                               title: String(localized: "Wrote \(name) (\(AssetSize.label(bytes)))", bundle: .module))
        case .assetDownloaded(let name, let bytes, let host):
            return AgentLogRow(id: id, symbol: "arrow.down.circle.fill", tone: .accent,
                               title: String(localized: "Downloaded \(name) (\(AssetSize.label(bytes))) from \(host)", bundle: .module))
        case .namedApp(let name):
            return AgentLogRow(id: id, symbol: "textformat", tone: .accent, title: String(localized: "Named the app \(name)", bundle: .module))
        case .updatedNotes:
            return AgentLogRow(id: id, symbol: "note.text", tone: .accent, title: String(localized: "Updated project notes", bundle: .module))
        case .renamedApp(let name):
            return AgentLogRow(id: id, symbol: "textformat", tone: .accent, title: String(localized: "Renamed to \(name)", bundle: .module))
        case .toolError(let name, let message):
            return AgentLogRow(id: id, symbol: "exclamationmark.triangle.fill", tone: .warning,
                               title: String(localized: "\(label(of: name)) failed", bundle: .module, comment: "The argument is a tool name, such as Write file"), message: message)
        case .userAdded(let text):
            var row = AgentLogRow(id: id, symbol: "person.crop.circle.fill", tone: .accent, title: String(localized: "You added", bundle: .module, comment: "Run log: heading of a message the user added mid-run"), message: text)
            row.isUserMessage = true
            return row
        case .askedQuestions(let count):
            return AgentLogRow(id: id, symbol: "questionmark.bubble", tone: .accent,
                               title: String(localized: "Asked \(count) questions", bundle: .module))
        case .ranApp(let outcome, let ranForMs, let final, let screenshot, _, let steps, let extra, let hangMs, let peakBytes, _):
            let detail = ranForMs > 0 ? secondsLabel(milliseconds: ranForMs) : nil
            var shown: AgentLogRow
            if outcome == .stoppedByUser {
                shown = AgentLogRow(id: id, symbol: "hand.raised.fill", tone: .neutral, title: String(localized: "You stopped the check", bundle: .module),
                                    detail: detail)
            } else {
                shown = AgentLogRow(id: id, symbol: outcome == .running ? "play.circle.fill" : "exclamationmark.octagon.fill",
                                    tone: outcome == .running ? .success : .failure,
                                    title: runTitle(outcome, final: final),
                                    detail: detail, screenshot: screenshot)
            }
            shown.stepLines = AgentStepFeed.lines(steps ?? [])
            shown.notes = AgentStepFeed.notes(hangMs: hangMs, peakBytes: peakBytes)
            shown.screenshots = Array(([screenshot].compactMap { $0 } + (extra ?? [])).prefix(AgentStepFeed.maxThumbnails))
            return shown
        case .ranTests(let passed, let failed, let outcome, let runningTest):
            return testRow(id: id, passed: passed, failed: failed, outcome: outcome, runningTest: runningTest)
        case .stoppedInBackground:
            return AgentLogRow(id: id, symbol: "moon.zzz", tone: .warning, title: String(localized: "Stopped in background", bundle: .module))
        case .askedNetworkAccess(let domain):
            return AgentLogRow(id: id, symbol: "globe", tone: .accent, title: String(localized: "Asked to use", bundle: .module, comment: "Run log: the agent asked for network access; the domain follows"), fileName: domain)
        case .networkAccess(let domain, let approved):
            return AgentLogRow(id: id, symbol: approved ? "checkmark.circle" : "xmark.circle", tone: approved ? .success : .warning,
                               title: approved ? String(localized: "Network access allowed", bundle: .module)
                                   : String(localized: "Network access denied", bundle: .module), fileName: domain)
        case .pausedForNetwork:
            return AgentLogRow(id: id, symbol: "wifi.exclamationmark", tone: .warning, title: String(localized: "Lost the connection while away", bundle: .module),
                               detail: String(localized: "Continued when you came back", bundle: .module))
        case .thinkingDropped:
            return AgentLogRow(id: id, symbol: "brain", tone: .muted, title: String(localized: "Earlier reasoning couldn't be reused", bundle: .module))
        case .readDesignGuide(let topic):
            return AgentLogRow(id: id, symbol: "book", tone: .neutral,
                               title: String(localized: "Read design guide: \(DesignGuideCatalog.topics.first { $0.slug == topic }?.title ?? topic)", bundle: .module))
        case .lookedUpDocs(_, let label):
            return AgentLogRow(id: id, symbol: "doc.text.magnifyingglass", tone: .neutral,
                               title: String(localized: "Looked up Apple docs: \(label)", bundle: .module))
        case .readPage(_, let title, let host, let slice, _):
            return AgentLogRow(id: id, symbol: "globe", tone: .neutral, title: String(localized: "Read \(title)", bundle: .module, comment: "Run log: the agent read a web page with this title"),
                               detail: "\(host) · \(sliceLabel(slice))")
        case .searchedWeb(let query, let results):
            return AgentLogRow(id: id, symbol: "magnifyingglass", tone: .neutral, title: String(localized: "Searched the web: “\(query)”", bundle: .module),
                               detail: String(localized: "\(results) results", bundle: .module))
        case .viewedAttachment(let name):
            return AgentLogRow(id: id, symbol: "eye", tone: .muted, title: String(localized: "Looked at \(name)", bundle: .module))
        case .addedToApp(let attachment, let asset, _):
            return AgentLogRow(id: id, symbol: "paperclip.badge.ellipsis", tone: .accent,
                               title: asset == attachment
                                   ? String(localized: "Added \(attachment) to the app", bundle: .module)
                                   : String(localized: "Added \(attachment) to the app as \(asset)", bundle: .module))
        case .addedPackage(let name, let tag, let license):
            return AgentLogRow(id: id, symbol: "shippingbox", tone: .accent, title: String(localized: "Added \(name) \(tag)", bundle: .module, comment: "Run log: a Swift package was added; name and version"), detail: license)
        case .removedPackage(let name):
            return AgentLogRow(id: id, symbol: "shippingbox", tone: .muted, title: String(localized: "Removed \(name)", bundle: .module))
        case .compiledPackage(let name, let index, let total, let ms):
            return AgentLogRow(id: id, symbol: "hammer", tone: .muted, title: String(localized: "Compiled \(name) (\(String(index)) of \(String(total)))", bundle: .module),
                               detail: secondsLabel(milliseconds: ms))
        case .turnUsage(let turn, let usage, let cost):
            let detail = usageLabel(usage) + (cost.map { " · " + Pricing.format($0) } ?? "")
            return AgentLogRow(id: id, symbol: "sparkle", tone: .muted, title: String(localized: "Turn \(String(turn))", bundle: .module, comment: "Run log: heading of a model turn, with its number"), detail: detail,
                               isTurnHeader: true)
        }
    }

    private static func reportsEffect(_ kind: AgentLogEntry.Kind, of tool: String) -> Bool {
        switch kind {
        case .fileWritten: tool == "write_file" || tool == AgentTools.editFileName
        case .fileDeleted, .assetDeleted: tool == "delete_file"
        case .assetWritten: tool == "write_asset"
        case .assetDownloaded: tool == "download_asset"
        case .build: tool == "build"
        case .toolError(let name, _): name == tool
        case .toolCall, .namedApp, .turnUsage, .askedQuestions, .userAdded, .stoppedInBackground, .thinkingDropped, .pausedForNetwork,
             .askedNetworkAccess, .networkAccess: false
        case .ranApp: tool == "run"
        case .ranTests: tool == AgentTools.testName
        case .readDesignGuide: tool == "design_guide"
        case .lookedUpDocs: tool == "apple_docs"
        case .readPage: tool == "read_page"
        case .searchedWeb: tool == "web_search"
        case .viewedAttachment: tool == AgentTools.viewAttachmentName
        case .addedToApp: tool == AgentTools.addToAppName
        case .renamedApp: tool == AgentTools.renameAppName
        case .updatedNotes: tool == AgentTools.updateNotesName
        case .addedPackage: tool == AgentTools.addPackageName
        case .removedPackage: tool == AgentTools.removePackageName
        case .compiledPackage: false
        }
    }

    private static func callRow(id: Int, name: String, target: String?, isRunning: Bool) -> AgentLogRow {
        let (symbol, running, done): (String, String, String) = switch name {
        case "list_files": ("list.bullet",
            String(localized: "Listing files", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Listed files", bundle: .module, comment: "Run log: tool call that ended"))
        case AgentTools.grepFilesName: ("magnifyingglass",
            String(localized: "Searching for", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Search for", bundle: .module, comment: "Run log: tool call that ended"))
        case "read_file": ("doc.text.magnifyingglass",
            String(localized: "Reading", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Read", bundle: .module, comment: "Run log: tool call that ended"))
        case "write_file": ("square.and.pencil",
            String(localized: "Writing", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Write", bundle: .module, comment: "Run log: tool call that ended"))
        case AgentTools.editFileName: ("pencil.line",
            String(localized: "Editing", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Edit", bundle: .module, comment: "Run log: tool call that ended"))
        case "delete_file": ("trash",
            String(localized: "Deleting", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Delete", bundle: .module, comment: "Run log: tool call that ended"))
        case "build": ("hammer",
            String(localized: "Building", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Build", bundle: .module, comment: "Run log: tool call that ended"))
        case "run": ("play.circle",
            String(localized: "Running the app", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Run", bundle: .module, comment: "Run log: tool call that ended"))
        case AgentTools.testName: ("diamond",
            String(localized: "Running tests", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Run tests", bundle: .module, comment: "Run log: tool call that ended"))
        case "design_guide": ("book",
            String(localized: "Reading the design guide", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Read design guide", bundle: .module, comment: "Run log: tool call that ended"))
        case "apple_docs": ("doc.text.magnifyingglass",
            String(localized: "Looking up Apple docs", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Look up Apple docs", bundle: .module, comment: "Run log: tool call that ended"))
        case "write_asset": ("doc.badge.plus",
            String(localized: "Writing", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Write", bundle: .module, comment: "Run log: tool call that ended"))
        case "download_asset": ("arrow.down.circle",
            String(localized: "Downloading", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Download", bundle: .module, comment: "Run log: tool call that ended"))
        case "read_page": ("globe",
            String(localized: "Reading", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Read", bundle: .module, comment: "Run log: tool call that ended"))
        case "web_search": ("magnifyingglass",
            String(localized: "Searching the web", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Search the web", bundle: .module, comment: "Run log: tool call that ended"))
        case "view_attachment": ("eye",
            String(localized: "Looking at", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Look at", bundle: .module, comment: "Run log: tool call that ended"))
        case "add_to_app": ("paperclip.badge.ellipsis",
            String(localized: "Adding to the app", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Add to the app", bundle: .module, comment: "Run log: tool call that ended"))
        case "rename_app": ("textformat",
            String(localized: "Renaming the app", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Rename the app", bundle: .module, comment: "Run log: tool call that ended"))
        case AgentTools.setBuildSettingName: ("slider.horizontal.3",
            String(localized: "Changing a build setting", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Change a build setting", bundle: .module, comment: "Run log: tool call that ended"))
        case AgentTools.updateNotesName: ("note.text",
            String(localized: "Updating project notes", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Update project notes", bundle: .module, comment: "Run log: tool call that ended"))
        case "add_package": ("shippingbox",
            String(localized: "Adding", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Add", bundle: .module, comment: "Run log: tool call that ended"))
        case "remove_package": ("shippingbox",
            String(localized: "Removing", bundle: .module, comment: "Run log: tool call in progress"),
            String(localized: "Remove", bundle: .module, comment: "Run log: tool call that ended"))
        default: ("wrench.and.screwdriver", name, name)
        }
        return AgentLogRow(id: id, symbol: symbol, tone: .neutral, title: isRunning ? running : done,
                           fileName: target, isPending: isRunning)
    }

    /// The `test` card, styled like the run card: counts lead, and a timeout or crash names the test it stopped in.
    /// Diamonds, as in Xcode's test navigator, so a passing run never reads as the green seal of a built app.
    private static func testRow(id: Int, passed: Int, failed: Int, outcome: TestRunResult.Outcome,
                                runningTest: String?) -> AgentLogRow {
        let counts = failed > 0
            ? String(localized: "\(String(passed)) passed, \(String(failed)) failed", bundle: .module)
            : String(localized: "\(String(passed)) passed", bundle: .module)
        let stoppedIn = [runningTest.map { String(localized: "in \($0)", bundle: .module, comment: "The test a run stopped in") },
                         passed + failed > 0 ? counts : nil]
            .compactMap { $0 }.joined(separator: " · ")
        let detail = stoppedIn.isEmpty ? nil : stoppedIn
        let (symbol, tone, title): (String, AgentLogRow.Tone, String) = switch outcome {
        case .passed, .failed:
            failed == 0
                ? ("checkmark.diamond.fill", .success, String(localized: "Ran tests: \(String(passed)) passed", bundle: .module))
                : ("xmark.diamond.fill", .failure,
                   String(localized: "Ran tests: \(String(passed)) passed, \(String(failed)) failed", bundle: .module))
        case .noTests: ("diamond", .warning, String(localized: "No tests ran", bundle: .module))
        case .timedOut: ("clock.badge.exclamationmark", .failure, String(localized: "Tests timed out", bundle: .module))
        case .crashed: ("exclamationmark.octagon.fill", .failure, String(localized: "Tests crashed", bundle: .module))
        case .launchFailed: ("exclamationmark.octagon.fill", .failure, String(localized: "Tests didn't launch", bundle: .module))
        case .buildFailed: ("xmark.circle.fill", .failure, String(localized: "Tests didn't build", bundle: .module))
        case .interrupted: ("pause.circle.fill", .warning, String(localized: "Tests interrupted", bundle: .module))
        case .unavailable: ("diamond", .neutral, String(localized: "Tests not available", bundle: .module))
        }
        let shownDetail = outcome == .passed || outcome == .failed ? nil : detail
        return AgentLogRow(id: id, symbol: symbol, tone: tone, title: title, detail: shownDetail)
    }

    private static func runTitle(_ outcome: AgentAppRunOutcome, final: Bool) -> String {
        switch outcome {
        case .running:
            final ? String(localized: "Final check: healthy", bundle: .module)
                  : String(localized: "Ran the app: healthy", bundle: .module)
        case .crashed:
            final ? String(localized: "Final check: crashed", bundle: .module)
                  : String(localized: "Ran the app: crashed", bundle: .module)
        case .launchFailed:
            final ? String(localized: "Final check: didn't launch", bundle: .module)
                  : String(localized: "Ran the app: didn't launch", bundle: .module)
        case .stoppedByUser:
            final ? String(localized: "Final check: stopped", bundle: .module)
                  : String(localized: "Ran the app: stopped", bundle: .module)
        case .unavailable:
            final ? String(localized: "Final check: not available", bundle: .module)
                  : String(localized: "Ran the app: not available", bundle: .module)
        }
    }

    private static func secondsLabel(milliseconds: Int) -> String {
        String(localized: "\(String(format: "%.1f", Double(milliseconds) / 1000)) s", bundle: .module,
               comment: "A duration in seconds")
    }

    /// The UI's form of `AgentFormat.usage`, which stays English for the run log.
    private static func usageLabel(_ usage: TokenUsage) -> String {
        let input = AgentFormat.tokens(usage.input), output = AgentFormat.tokens(usage.output)
        let cached = usage.cacheRead + usage.cacheWrite
        guard cached > 0 else { return String(localized: "\(input) in · \(output) out", bundle: .module, comment: "Token counts") }
        return String(localized: "\(input) in · \(output) out · \(AgentFormat.tokens(cached)) cached", bundle: .module,
                      comment: "Token counts")
    }

    /// The UI's form of `PageSlice.label`, which stays English for `agent.json`.
    private static func sliceLabel(_ slice: PageSlice) -> String {
        switch slice {
        case .outline: String(localized: "outline", bundle: .module, comment: "Which part of a web page was read")
        case .section(let n): String(localized: "section \(String(n))", bundle: .module)
        case .query: slice.label
        case .links: String(localized: "links", bundle: .module, comment: "Which part of a web page was read")
        }
    }

    static func label(of tool: String) -> String {
        switch tool {
        case "list_files": String(localized: "List files", bundle: .module)
        case AgentTools.grepFilesName: String(localized: "Search files", bundle: .module)
        case "read_file": String(localized: "Read file", bundle: .module)
        case "write_file": String(localized: "Write file", bundle: .module)
        case AgentTools.editFileName: String(localized: "Edit file", bundle: .module)
        case "delete_file": String(localized: "Delete file", bundle: .module)
        case "build": String(localized: "Build", bundle: .module)
        case "run": String(localized: "Run the app", bundle: .module)
        case AgentTools.testName: String(localized: "Run tests", bundle: .module)
        case "design_guide": String(localized: "Read design guide", bundle: .module)
        case "apple_docs": String(localized: "Look up Apple docs", bundle: .module)
        case "write_asset": String(localized: "Write asset", bundle: .module)
        case "download_asset": String(localized: "Download asset", bundle: .module)
        case "read_page": String(localized: "Read page", bundle: .module)
        case "web_search": String(localized: "Search the web", bundle: .module)
        case "view_attachment": String(localized: "View attachment", bundle: .module)
        case "add_to_app": String(localized: "Add to app", bundle: .module)
        case "rename_app": String(localized: "Rename the app", bundle: .module)
        case AgentTools.setBuildSettingName: String(localized: "Change a build setting", bundle: .module)
        case AgentTools.updateNotesName: String(localized: "Update project notes", bundle: .module)
        case "add_package": String(localized: "Add package", bundle: .module)
        case "remove_package": String(localized: "Remove package", bundle: .module)
        default: tool
        }
    }
}
