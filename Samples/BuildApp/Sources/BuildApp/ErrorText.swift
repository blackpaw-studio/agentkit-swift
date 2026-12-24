import AgentKit
import AgentKitBuild

/// The person's sentence for an error from a build or an SDK download.
public func errorText(_ error: any Error, host: BuildHost) -> String {
    switch error {
    // No `localizedDescription`: these two need the app's name when they are read.
    case let error as SDKDownloadError: error.message(host: host)
    case let error as GuestNotifyError: error.message(host: host)
    // With no SDK installed, a build throws `SDKLocatorError`, which has no text of its own: say what to do.
    // Every other error keeps its own words.
    default: BuildSetupMessage.message(for: error, sdkMissing: "Download an iOS SDK in Settings, then build again.").user
    }
}
