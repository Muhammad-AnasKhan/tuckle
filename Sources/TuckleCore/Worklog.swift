import Foundation

/// How long something was running in each project, per day. Kept on this Mac only.
public struct Worklog {
    static let daysKept = 31

    /// Seconds by project, by day, such as "2026-12-28"
    private var days: [String: [String: Double]]
    private let file: URL?
    private var lastTick: Date?
    private var savedAt = Date.distantPast

    public init(file: URL?) {
        self.file = file
        days = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: [String: Double]].self, from: $0) } ?? [:]
    }

    /// Call this about once a second while there are activities.
    public mutating func tick(_ activities: [Activity], now: Date = Date()) {
        defer { lastTick = now }
        // A longer gap means that nothing was going on, or that the Mac was asleep.
        guard let lastTick, case let passed = now.timeIntervalSince(lastTick), passed > 0, passed < 5 else { return }
        // Two things at once in one project still take the same time. Waiting for you doesn't count.
        for project in Set(activities.filter { $0.state == .running && !$0.isBackground }.compactMap(\.project)) {
            days[Self.key(now), default: [:]][project, default: 0] += passed
        }
        if now.timeIntervalSince(savedAt) > 30 { save(now: now) }
    }

    /// The longest first, without what took less than a minute.
    public func today(now: Date = Date()) -> [(project: String, seconds: Double)] {
        (days[Self.key(now)] ?? [:]).filter { $0.value >= 60 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { ($0.key, $0.value) }
    }

    public mutating func save(now: Date = Date()) {
        savedAt = now
        for old in days.keys.sorted().dropLast(Self.daysKept) { days[old] = nil }
        guard let file, let data = try? JSONEncoder().encode(days) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private static func key(_ date: Date) -> String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}

/// 2h 5m, or 40m
public func hoursAndMinutes(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
}
