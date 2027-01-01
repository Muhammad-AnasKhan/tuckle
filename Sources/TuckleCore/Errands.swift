import Foundation

// Things you wait for that aren't work in a project: downloads and timers.

extension Message {
    public static let downloadPrefix = "download-"
    public static let timerPrefix = "timer-"
}

extension Activity {
    public var isDownload: Bool { id.hasPrefix(Message.downloadPrefix) }
    public var isTimer: Bool { id.hasPrefix(Message.timerPrefix) }

    /// Whether a timer has run out without having said so yet.
    public func isDue(at now: Date = Date()) -> Bool {
        isTimer && state == .running && now >= startedAt.addingTimeInterval(expected ?? 0)
    }
}

/// A file's name without what browsers add while it is on its way. Chrome hides some names until the end.
public func downloadName(_ file: URL?) -> String {
    guard let file, !file.lastPathComponent.hasPrefix("Unconfirmed ") else { return "Download" }
    return ["download", "crdownload", "part"].contains(file.pathExtension) ? file.deletingPathExtension().lastPathComponent : file.lastPathComponent
}

/// Seconds in "10", "10m", "90s" or "1h". A bare number is minutes.
public func seconds(in text: String) -> Double? {
    let units: [Character: Double] = ["s": 1, "m": 60, "h": 3600]
    let unit = text.last.flatMap { units[$0] }
    guard let number = Double(unit == nil ? text : String(text.dropLast())), number.isFinite else { return nil }
    let seconds = number * (unit ?? 60)
    return (1...86_400).contains(seconds) ? seconds : nil
}
