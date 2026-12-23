import Foundation

/// What a `Tests/` file may contain, beyond being Swift. Tests compile into the app module, next to a generated `main`.
public enum TestsRules {
    public static let topLevelCodeMessage = "Tests/ files can't contain top-level code"

    /// Test files whose name matches an app file (ignoring case): one module can't hold two files of one name.
    public static func nameClashes(appFiles: [String], testFiles: [String]) -> [Diagnostic] {
        let app = Set(appFiles.map { $0.lowercased() })
        return testFiles.filter { app.contains(URL(fileURLWithPath: $0).lastPathComponent.lowercased()) }.map { path in
            Diagnostic(file: path, line: 1, column: 1, severity: .error,
                       message: "\(path) has the same name as the app file \(URL(fileURLWithPath: path).lastPathComponent); rename the test file")
        }
    }

    /// Compiler errors about top-level code in a test file, said plainly. Other diagnostics are unchanged.
    public static func mapDiagnostics(_ diagnostics: [Diagnostic]) -> [Diagnostic] {
        diagnostics.map { diagnostic in
            guard diagnostic.severity == .error, let file = diagnostic.file,
                  file.hasPrefix(ProjectLayout.testsFolder + "/"), diagnostic.message.contains("at the top level") else { return diagnostic }
            return Diagnostic(file: file, line: diagnostic.line, column: diagnostic.column, severity: .error,
                              message: topLevelCodeMessage, notes: diagnostic.notes)
        }
    }

    /// Whether `source` has an `@main` attribute in code, skipping comments (nested block comments too) and string
    /// literals (single-line, multi-line and raw). A macro- or `#if`-produced `@main` isn't seen; the compiler's
    /// duplicate-main error backs this up. Takes time linear in the size of `source`, whatever it holds.
    public static func declaresMain(_ source: String) -> Bool {
        var contiguous = source
        return contiguous.withUTF8 { MainAttributeScan(bytes: $0).findsMain() }
    }
}
