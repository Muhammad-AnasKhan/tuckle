import CryptoKit
import Foundation

/// Remembers how long commands took, to say how long they will take next time.
public struct Durations {
    private static let samples = 5, maxCommands = 500

    private struct Entry: Codable {
        var seconds: [Double]
        var usedAt: Date
    }

    private var entries: [String: Entry]
    private let file: URL?

    public init(file: URL?) {
        self.file = file
        entries = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// Commands can contain passwords, so only a hash is ever stored.
    private static func key(_ command: String, _ project: String) -> String {
        SHA256.hash(data: Data("\(project)\n\(command)".utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The typical time, or nil for something new or too quick to matter.
    public func estimate(_ command: String, in project: String) -> Double? {
        guard let seconds = entries[Self.key(command, project)]?.seconds.sorted(), !seconds.isEmpty else { return nil }
        let median = seconds[seconds.count / 2]
        return median >= 3 ? median : nil
    }

    public mutating func record(_ command: String, in project: String, seconds: Double, now: Date = Date()) {
        let key = Self.key(command, project)
        entries[key] = Entry(seconds: Array(((entries[key]?.seconds ?? []) + [seconds]).suffix(Self.samples)), usedAt: now)
        if entries.count > Self.maxCommands, let oldest = entries.min(by: { $0.value.usedAt < $1.value.usedAt })?.key {
            entries[oldest] = nil
        }
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
