import Foundation

public enum ActivityState: String, Codable, CaseIterable, Sendable {
    case running, waiting, success, error

    /// Things that need you come first.
    var rank: Int {
        switch self {
        case .waiting: 0
        case .error: 1
        case .running: 2
        case .success: 3
        }
    }
}

/// One JSON line sent from the CLI to the app. Omitted fields keep their current value.
public struct Message: Codable, Equatable, Sendable {
    public enum Command: String, Codable, Sendable { case push, clear, list, quit, ask, focus, timer, today, turtle }

    public static let focusID = "focus"
    /// News about the turtle himself
    public static let turtleID = "turtle"
    /// Starts the id of a question from a script.
    public static let questionPrefix = "ask-"

    public var command: Command
    public var id: String?
    public var title: String?
    public var detail: String?
    public var progress: Double?
    public var state: ActivityState?
    /// Seconds until the activity disappears.
    public var ttl: Double?
    /// Owner process. An unfinished activity is dropped if this process dies without reporting back.
    public var pid: Int32?
    /// Where a click goes: a link if there is one, otherwise the app with this bundle ID.
    public var url: String?
    public var app: String?
    /// For `ask`: the tool Claude wants to use, where, and everything it would do.
    public var tool: String?
    public var folder: String?
    public var request: String?
    /// For `ask`: questions to answer instead of a yes or no.
    public var questions: [Question]?
    /// Something the activity just started doing.
    public var step: Step?
    /// The project this belongs to. It is what you see first, everywhere.
    public var project: String?
    /// What you asked for, to tell sessions in the same project apart.
    public var topic: String?
    /// Only an update: ignored when the activity is over or was dismissed.
    public var continues: Bool?
    /// The tool call this is about.
    public var call: ToolCall?
    /// How long this usually takes, in seconds.
    public var expected: Double?
    public var startedAt: Date?

    public init(_ command: Command, id: String? = nil, title: String? = nil, detail: String? = nil,
                progress: Double? = nil, state: ActivityState? = nil, ttl: Double? = nil, pid: Int32? = nil,
                url: String? = nil, app: String? = nil, step: Step? = nil, project: String? = nil) {
        self.project = project
        self.step = step
        self.command = command
        self.id = id
        self.title = title
        self.detail = detail
        self.progress = progress
        self.state = state
        self.ttl = ttl
        self.pid = pid
        self.url = url
        self.app = app
    }
}

public struct Reply: Codable, Sendable {
    public var error: String?
    public var activities: [Activity]?
    public var text: String?
    /// Your answer to `ask`. Missing means you didn't answer, so Claude's own prompt decides.
    public var allow: Bool?
    /// Your answers to `ask`, by question.
    public var answers: [String: String]?

    public init(error: String? = nil, activities: [Activity]? = nil, allow: Bool? = nil, answers: [String: String]? = nil,
                text: String? = nil) {
        self.text = text
        self.answers = answers
        self.allow = allow
        self.error = error
        self.activities = activities
    }
}

public struct Activity: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var detail: String?
    public var progress: Double?
    public var state: ActivityState
    public var startedAt: Date
    public var updatedAt: Date
    public var finishedAt: Date?
    public var expiresAt: Date?
    public var pid: Int32?
    public var url: String?
    public var app: String?
    /// The latest few, oldest first.
    public var steps: [Step]?
    public var topic: String?
    public var project: String?
    public var expected: Double?
    /// Where it ran, so that something can be done about it there.
    public var folder: String?

    /// 0...0.97 while it runs, or nil without an estimate. Never full, because an estimate can be wrong.
    public func estimatedProgress(at now: Date = Date()) -> Double? {
        guard state == .running, let expected else { return nil }
        return min(max(now.timeIntervalSince(startedAt) / expected, 0), 0.97)
    }

    /// Seconds left, or nil without an estimate or once it takes longer than usual.
    public func estimatedTimeLeft(at now: Date = Date()) -> Double? {
        guard state == .running, let expected else { return nil }
        let left = expected - now.timeIntervalSince(startedAt)
        return left > 0 ? left : nil
    }
}

public struct ActivityStore: Equatable {
    public private(set) var activities: [Activity] = []
    /// The latest result of each activity that finished, newest first, including ones already gone.
    public private(set) var finished: [Activity] = []

    public init() {}

    /// Returns true when the activity just entered a state worth drawing attention to.
    public mutating func push(_ message: Message, now: Date = Date()) -> Bool {
        let id = message.id ?? "default"
        let existing = activities.first { $0.id == id }
        if message.continues == true, existing == nil || existing?.finishedAt != nil { return false }
        var activity = existing ?? Activity(id: id, title: id, state: .running, startedAt: now, updatedAt: now)
        let state = message.state ?? activity.state

        // Going back to work after finishing is a new run, so the clock restarts.
        if state == .running, activity.finishedAt != nil {
            activity.startedAt = now
            activity.steps = nil
            activity.expected = nil
        }
        if state != activity.state { activity.progress = nil }

        activity.state = state
        activity.title = message.title ?? activity.title
        activity.detail = message.detail ?? activity.detail
        if let progress = message.progress { activity.progress = min(max(progress, 0), 1) }
        activity.updatedAt = now
        activity.topic = message.topic ?? activity.topic
        activity.project = message.project ?? activity.project
        activity.expected = message.expected ?? activity.expected
        activity.folder = message.folder ?? activity.folder
        activity.startedAt = message.startedAt ?? activity.startedAt
        if let step = message.step { activity.steps = Array(((activity.steps ?? []) + [step]).suffix(3)) }
        activity.url = message.url ?? activity.url
        activity.app = message.app ?? activity.app

        let finished = state == .success || state == .error
        activity.finishedAt = finished ? (activity.finishedAt ?? now) : nil
        activity.pid = finished ? nil : (message.pid ?? activity.pid)
        // Results make way quickly. They stay in `finished` for when you look.
        let ttl = message.ttl ?? (state == .success ? 5 : state == .error ? 60 : nil)
        activity.expiresAt = ttl.map { now.addingTimeInterval($0) }

        if activity.finishedAt != nil {
            self.finished.removeAll { $0.id == id }
            self.finished.insert(activity, at: 0)
            self.finished = Array(self.finished.prefix(10))
        }
        activities.removeAll { $0.id == id }
        activities.append(activity)
        activities.sort { ($0.state.rank, $1.updatedAt) < ($1.state.rank, $0.updatedAt) }
        return state != .running && state != existing?.state
    }

    /// Clears one activity, or all of them when id is nil.
    public mutating func clear(id: String?) {
        activities.removeAll { id == nil || $0.id == id }
    }

    public mutating func prune(now: Date = Date(), isAlive: (Int32) -> Bool = processIsAlive) {
        activities.removeAll { activity in
            if let expiry = activity.expiresAt, expiry <= now { return true }
            if let pid = activity.pid, !isAlive(pid) { return true }
            return false
        }
    }
}

public func processIsAlive(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0 || errno != ESRCH
}
