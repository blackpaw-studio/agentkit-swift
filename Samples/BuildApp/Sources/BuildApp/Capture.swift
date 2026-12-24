import AgentKitGuestCapture
import Foundation

/// Call in the process that runs the built app, before the app's code. Output goes to `output.log` and a crash to
/// `crash.txt`, both inside `folder`.
public func startCapture(into folder: URL) -> Bool {
    osw_capture_install(folder.path) == 0
}
