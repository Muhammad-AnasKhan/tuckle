import Foundation
import TuckleCore

enum Settings {
    static let nextEvent = "nextEvent"
    static let music = "music"
    static let sounds = "sounds"
    static let ci = "ci"
    static let approvals = "approvals"
    static let openOnSuccess = "openOnSuccess"
    static let openOnError = "openOnError"
    static let openOnWaiting = "openOnWaiting"

    private static let defaults: UserDefaults = {
        let defaults = UserDefaults(suiteName: "dev.tuckle.app")!
        defaults.register(defaults: [nextEvent: false, sounds: false, ci: true, music: true, approvals: true, openOnSuccess: true, openOnError: true, openOnWaiting: true])
        return defaults
    }()

    static func isOn(_ key: String) -> Bool { defaults.bool(forKey: key) }
    static func toggle(_ key: String) { defaults.set(!isOn(key), forKey: key) }

    static func opensNotch(for state: ActivityState) -> Bool {
        switch state {
        case .running: false
        case .success: isOn(openOnSuccess)
        case .error: isOn(openOnError)
        case .waiting: isOn(openOnWaiting)
        }
    }
}

/// A per-user launch agent. SMAppService would need an app bundle, and Tuckle is a plain executable.
enum LoginItem {
    static let label = "dev.tuckle.app"
    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(label).plist")

    static var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func set(_ on: Bool) throws {
        guard on else {
            if isOn { try FileManager.default.removeItem(at: file) }
            return
        }
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path else {
            throw CocoaError(.fileNoSuchFile)
        }
        let agent: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, "app"],
            "RunAtLoad": true,
            // Comes back after a crash, but stays closed after you quit it.
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0).write(to: file, options: .atomic)
    }
}
