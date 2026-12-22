import Foundation

/// How a host says a build compiled but its result couldn't be made to run (signing or loading it failed).
///
/// The host returns `AgentBuildResult.unavailable(AgentUnrunnableBuild.reason(...))`. The run ends as any unavailable
/// build does, but it is presented as a load failure, not as a compiler that couldn't run. The mark is part of the reason,
/// so it is saved with the request and reads the same after a relaunch.
public enum AgentUnrunnableBuild {
    private static let mark = "built-not-loaded: "

    public static func reason(_ detail: String) -> String { mark + detail }

    /// The detail of a marked reason; nil for any other reason.
    public static func detail(in reason: String) -> String? {
        reason.hasPrefix(mark) ? String(reason.dropFirst(mark.count)) : nil
    }
}
