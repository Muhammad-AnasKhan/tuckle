import Foundation

extension Message {
    /// Records where this message came from, so clicking the activity can go back there.
    /// Uses an exact link where the app offers one, otherwise just the app itself.
    public mutating func setOrigin(from environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard command == .push || command == .ask, url == nil else { return }
        app = environment["__CFBundleIdentifier"]
        if app == "com.anthropic.claudefordesktop", let session = environment["CLAUDE_CODE_HOST_SESSION_ID"] {
            url = "claude://code/continue?session=\(session)"
        } else if app?.hasPrefix("dev.warp.") == true {
            url = environment["WARP_FOCUS_URL"]
        }
    }
}
