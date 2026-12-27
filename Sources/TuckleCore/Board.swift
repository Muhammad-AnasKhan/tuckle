import Foundation

/// What is going on and which requests are waiting for you, kept consistent with each other.
public struct Board: Equatable {
    /// How long the closed notch keeps naming the same activity. Without this, busy sessions
    /// would take turns several times a second.
    static let holdTime = 6.0
    /// How long it shows a result before moving on to something that is still running.
    static let resultTime = 2.5

    private struct Call: Equatable {
        var key: String
        var id: String
    }

    private var store = ActivityStore()
    /// Oldest first and shown one at a time, so a new request can't slide under your click.
    public private(set) var approvals: [Approval] = []
    /// Announced tool calls, newest last. A request doesn't say which call it is about, so it is looked up here.
    private var calls: [Call] = []
    private var finishedCalls: [String] = []
    private var currentID: String?
    private var currentSince = Date.distantPast
    /// Keeps the current activity in place while you are pointing at it.
    public var isHeld = false

    public init() {}

    public var activities: [Activity] { store.activities }
    /// The latest results, newest first, including ones already gone.
    public var finished: [Activity] { store.finished }
    /// The one activity to show large, and to name while the notch is closed.
    public var current: Activity? { activities.first { $0.id == currentID } }
    /// All the others, in an order that doesn't depend on who did something last. A row must not move under your click.
    public var others: [Activity] {
        activities.filter { $0.id != currentID }.sorted { ($0.state.rank, $0.startedAt, $0.id) < ($1.state.rank, $1.startedAt, $1.id) }
    }

    /// Returns true when the activity just entered a state worth drawing attention to.
    public mutating func push(_ message: Message, now: Date = Date()) -> Bool {
        var message = message
        let id = message.id ?? "default"
        if let call = message.call, let callID = call.id {
            if call.isOver {
                finishedCalls = (finishedCalls + [callID]).suffix(100)
                approvals.removeAll { $0.call?.id == callID }
            } else {
                calls = (calls + [Call(key: "\(id) \(call.key)", id: callID)]).suffix(200)
            }
        }
        if message.state == .success || message.state == .error {
            // The turn is over, and so are its own requests. Helpers can still be waiting.
            approvals.removeAll { $0.activityID == id && $0.call?.agentID == nil }
        }
        // Other things happen while a request waits, such as another tool of the same turn or a message
        // you send meanwhile. None of them answers it.
        if approvals.contains(where: { $0.activityID == id }) {
            message.state = nil
            message.detail = nil
        }
        let isNews = store.push(message, now: now)
        chooseCurrent(now: now)
        return isNews
    }

    /// Whether a request is about a call that has finished already, because the answer overtook the question.
    public func isAnswered(_ message: Message) -> Bool {
        callID(for: message).map(finishedCalls.contains) ?? false
    }

    /// Adds a request, or returns nil when the message has nothing to answer.
    public mutating func ask(_ message: Message, now: Date = Date()) -> Approval? {
        var message = message
        let callID = callID(for: message)
        message.call?.id = callID
        guard let approval = Approval(message) else { return nil }
        message.command = .push
        message.call = nil
        _ = store.push(message, now: now)
        approvals.append(approval)
        chooseCurrent(now: now)
        return approval
    }

    /// Takes a request away, because it was answered here or in the agent itself.
    /// With `stillWaiting` it only leaves the notch, and the agent goes on waiting.
    public mutating func end(_ id: Approval.ID, stillWaiting: Bool = false, now: Date = Date()) {
        guard let index = approvals.firstIndex(where: { $0.id == id }) else { return }
        let activityID = approvals.remove(at: index).activityID
        if !stillWaiting, activities.contains(where: { $0.id == activityID && $0.state == .waiting }) {
            _ = push(Message(.push, id: activityID, detail: "Working", state: .running), now: now)
        }
    }

    public mutating func clear(id: String?, now: Date = Date()) {
        store.clear(id: id)
        dropOrphans()
        chooseCurrent(now: now)
    }

    /// Call this regularly while there are activities.
    public mutating func prune(now: Date = Date(), isAlive: (Int32) -> Bool = processIsAlive) {
        store.prune(now: now, isAlive: isAlive)
        dropOrphans()
        chooseCurrent(now: now)
    }

    private mutating func dropOrphans() {
        let known = Set(activities.map(\.id))
        approvals.removeAll { !known.contains($0.activityID) }
    }

    private func callID(for message: Message) -> String? {
        guard let call = message.call else { return nil }
        let key = "\(message.id ?? "default") \(call.key)"
        // Two identical calls at once each get an id of their own.
        return call.id ?? calls.last { known in
            known.key == key && !approvals.contains { $0.call?.id == known.id }
        }?.id
    }

    private mutating func chooseCurrent(now: Date) {
        let next: Activity?
        if let waiting = activities.first(where: { $0.id == approvals.first?.activityID }) {
            next = waiting
        } else if let waiting = activities.first(where: { $0.state == .waiting }) {
            next = current?.state == .waiting ? current : waiting
        } else if let current, isHeld || keeps(current, at: now) {
            next = current
        } else {
            let unfinished = activities.filter { $0.finishedAt == nil }
            next = (unfinished.isEmpty ? activities : unfinished).max { $0.updatedAt < $1.updatedAt }
        }
        guard next?.id != currentID else { return }
        currentID = next?.id
        currentSince = now
    }

    private func keeps(_ activity: Activity, at now: Date) -> Bool {
        if let finishedAt = activity.finishedAt { return now.timeIntervalSince(finishedAt) < Self.resultTime }
        return now.timeIntervalSince(currentSince) < Self.holdTime
    }
}
