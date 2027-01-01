import AppKit
import SwiftUI
import TuckleCore

/// What the notch shows, and what happens when you use it.
@MainActor
final class NotchModel: ObservableObject {
    static let maxOthers = 4
    static let maxRecent = 3
    static let openWidth: CGFloat = 430
    static let margin: CGFloat = 10
    static let workWing: CGFloat = 84
    static let musicWing: CGFloat = 36

    enum Decision {
        case allow(Bool)
        case answers([String: String])
    }

    enum RequestStatus {
        case open
        case decided(Decision)
        case gone
    }

    enum Presentation: Equatable {
        case closed
        /// One line about something that just changed.
        case alert(Activity)
        case approval(Approval)
        /// Everything, while the pointer is over the notch.
        case home
    }

    @Published private(set) var board = Board()
    @Published var nowPlaying: NowPlaying?
    @Published var nextEvent: NextEventReader.Event?
    /// Looked up when you hover, so it costs nothing the rest of the time.
    @Published var charging: Charging?
    /// A full-screen app has the screen to itself unless something needs you.
    @Published var fullScreen = false
    @Published var hovering = false {
        didSet {
            board.isHeld = hovering
            if hovering, !oldValue { charging = Charging.read() }
        }
    }
    /// The row under the pointer. SwiftUI's onHover is unreliable in a window that is never active.
    @Published private(set) var pointedID: String?
    /// What opened the notch by itself: an activity or a request, until it closes again.
    @Published private var alertID: String?
    @Published private var showsApproval = false
    @Published var notch = CGSize(width: 185, height: 32)
    @Published var hasNotch = true
    /// Measured by the view once it knows what it shows.
    @Published var contentHeight: CGFloat = 0
    var rowFrames: [String: CGRect] = [:]

    let media = MediaHelper()
    private let nextEventReader = NextEventReader()
    private let downloads = Downloads()
    private var durations = Durations(file: URL(fileURLWithPath: TuckleSocket.defaultPath).deletingLastPathComponent().appendingPathComponent("durations.json"))
    private var worklog = Worklog(file: URL(fileURLWithPath: TuckleSocket.defaultPath).deletingLastPathComponent().appendingPathComponent("worklog.json"))
    /// The turtle grows with the work
    @Published private(set) var life = TurtleLife.load(from: NotchModel.lifeFile)
    private static let lifeFile = URL(fileURLWithPath: TuckleSocket.defaultPath).deletingLastPathComponent().appendingPathComponent("turtle.json")
    private static let timersFile = URL(fileURLWithPath: TuckleSocket.defaultPath).deletingLastPathComponent().appendingPathComponent("timers.json")
    private var savedTimers: [Activity] = []
    private var focusTask: Task<Void, Never>?
    private var decisions: [Approval.ID: Decision] = [:]
    private var alertTask: Task<Void, Never>?
    private var pruneTimer: Timer?

    init() {
        // Timers go on when the app restarts.
        savedTimers = (try? Data(contentsOf: Self.timersFile)).flatMap { try? JSONDecoder().decode([Activity].self, from: $0) } ?? []
        for timer in savedTimers { startTimer(timer.title, seconds: timer.expected ?? 0, id: timer.id, startedAt: timer.startedAt) }
    }

    // MARK: What to show

    var activities: [Activity] { board.activities }
    var approvals: [Approval] { board.approvals }
    var current: Activity? { board.current }
    var projects: [ProjectGroup] { board.projects }
    /// Everything but the project shown large.
    var others: [ProjectGroup] { Array(projects.dropFirst().prefix(Self.maxOthers)) }
    var hiddenCount: Int { max(0, projects.count - 1 - Self.maxOthers) }
    /// Results you may have missed, kept together by project. Anything still listed above isn't repeated.
    var recent: [ProjectGroup] {
        let latest = board.finished.filter { old in !activities.contains { $0.id == old.id } }.prefix(Self.maxRecent)
        var groups: [ProjectGroup] = []
        for activity in latest {
            if let project = activity.project, let index = groups.firstIndex(where: { $0.lead.project == project }) {
                groups[index].rest.append(activity)
            } else {
                groups.append(ProjectGroup(lead: activity, rest: []))
            }
        }
        return groups
    }

    var presentation: Presentation {
        if let approval = approvals.first, hovering || showsApproval { return .approval(approval) }
        if hovering { return .home }
        if let activity = activities.first(where: { $0.id == alertID }) { return .alert(activity) }
        return .closed
    }

    /// With nothing going on and no music, the notch is just the notch.
    var showsWings: Bool {
        fullScreen ? activities.contains { $0.state == .waiting } : !activities.isEmpty || isPlaying
    }
    /// A cover and moving bars need less room than a name.
    var wing: CGFloat { activities.isEmpty ? Self.musicWing : Self.workWing }
    var width: CGFloat { notch.width + 2 * wing }

    var isPlaying: Bool { nowPlaying?.playing == true }
    @Published private var walks = true
    /// What walks along the top of the screen: anything whose progress is known.
    var walkers: [Activity] {
        guard walks, !fullScreen else { return [] }
        return Array(activities.filter { ($0.expected != nil || $0.progress != nil) && $0.state != .waiting }.prefix(3))
    }

    /// Size of the black shape. The window itself never resizes.
    var size: CGSize {
        guard presentation != .closed else {
            return CGSize(width: showsWings ? width : notch.width, height: notch.height)
        }
        return CGSize(width: Self.openWidth, height: notch.height + contentHeight)
    }

    // MARK: Messages

    func handle(_ message: Message) -> Reply {
        switch message.command {
        case .push:
            let message = timed(message)
            // Only what was seen running, so that he can't be fed with made-up results
            if message.state == .success, let id = message.id, id != Message.focusID, id != Message.turtleID,
               let running = activities.first(where: { $0.id == id && $0.finishedAt == nil }) { grow(running.isCI ? .passedCI : .finished) }
            if board.push(message), let state = message.state, Settings.opensNotch(for: state) {
                alert(message.id ?? "default", state)
            }
        case .ask:
            return Reply(error: "this needs an open connection")
        case .clear:
            board.clear(id: message.id)
        case .list:
            return Reply(activities: activities)
        case .focus:
            startFocus(seconds: message.expected ?? 1500)
        case .timer:
            guard let seconds = message.expected else {
                let count = timers.count
                stopTimers()
                return Reply(text: count == 0 ? "No timer is running." : "Stopped.")
            }
            startTimer(message.title ?? "Timer", seconds: seconds)
            return Reply(text: "Counting down in the notch. To stop: tuckle timer stop")
        case .today:
            let projects = worklog.today()
            return Reply(text: projects.isEmpty ? "Nothing yet today."
                : projects.map { hoursAndMinutes($0.seconds).padding(toLength: 9, withPad: " ", startingAt: 0) + $0.project }.joined(separator: "\n"))
        case .turtle:
            return Reply(text: turtleReport)
        case .quit:
            worklog.save()
            // Leave time for the reply to reach the CLI.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.terminate(nil) }
        }
        updateTimer()
        return Reply()
    }

    /// Learns how long commands take, and adds what is known to one that starts. Agents are too different each time.
    private func timed(_ message: Message) -> Message {
        var message = message
        let existing = activities.first { $0.id == message.id }
        guard Agent.allCases.allSatisfy({ message.id?.hasPrefix($0.rawValue + "-") != true }),
              let title = message.title ?? existing?.title, let project = message.project ?? existing?.project else { return message }
        if message.state == .running {
            message.expected = message.expected ?? durations.estimate(title, in: project)
        } else if message.state == .success, let existing, existing.state == .running {
            // Only what was seen running, and only successes: a failure says little about how long success takes.
            let started = message.startedAt ?? existing.startedAt
            durations.record(title, in: project, seconds: Date().timeIntervalSince(started))
        }
        return message
    }

    // MARK: Focus and time

    var isFocusing: Bool { activities.contains { $0.id == Message.focusID && $0.state == .running } }

    /// What was active today, for when nothing is going on.
    var todaySummary: String? {
        let projects = worklog.today().prefix(3).map { "\($0.project) \(hoursAndMinutes($0.seconds))" }
        return projects.isEmpty ? nil : "Today: " + projects.joined(separator: " · ")
    }

    func startFocus(seconds: Double) {
        board.clear(id: Message.focusID)
        var message = Message(.push, id: Message.focusID, title: "Focus", state: .running)
        message.expected = seconds
        _ = board.push(message)
        updateTimer()
        focusTask?.cancel()
        focusTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, isFocusing else { return }
            if seconds >= 1200 { grow(.focused) }
            _ = handle(Message(.push, id: Message.focusID, detail: "\(Int(seconds / 60)) min done. Time for a break.", state: .success, ttl: 30))
        }
    }

    // MARK: Timers

    var timers: [Activity] { activities.filter { $0.isTimer && $0.state == .running } }

    func startTimer(_ title: String, seconds: Double, id: String = Message.timerPrefix + UUID().uuidString.prefix(8), startedAt: Date = Date()) {
        var message = Message(.push, id: id, title: title, state: .running)
        (message.expected, message.startedAt) = (seconds, startedAt)
        _ = board.push(message)
        updateTimer()
    }

    func stopTimers() {
        for timer in timers { dismiss(timer.id) }
    }

    private func ringTimers() {
        for timer in timers where timer.isDue() {
            // You asked for it, so it counts as something that needs you, and is heard.
            _ = handle(Message(.push, id: timer.id, detail: "Time’s up", state: .waiting, ttl: 300))
            if !Settings.isOn(Settings.sounds), !NotchApp.isHidden { NSSound(named: "Ping")?.play() }
            if timer.expected ?? 0 >= 60 { grow(.finished) }
        }
    }

    private func saveTimers() {
        let now = timers
        guard now.map(\.id).sorted() != savedTimers.map(\.id).sorted() else { return }
        savedTimers = now
        try? JSONEncoder().encode(now).write(to: Self.timersFile, options: .atomic)
    }

    // MARK: The turtle

    private func grow(_ event: TurtleLife.Event) {
        let news = life.record(event)
        life.save(to: Self.lifeFile)
        guard !news.isEmpty else { return }
        Task {
            // After the result that brought it about has been shown
            try? await Task.sleep(for: .seconds(3.5))
            _ = handle(Message(.push, id: Message.turtleID, title: life.name, detail: news.joined(separator: " "), state: .success, ttl: 8))
        }
    }

    /// The first time Tuckle starts, an egg rolls in and says hello. Otherwise an empty notch looks like nothing happened.
    func welcome() {
        guard !FileManager.default.fileExists(atPath: Self.lifeFile.path) else { return }
        life.save(to: Self.lifeFile)
        var message = Message(.push, id: Message.turtleID, title: "Hello!", state: .running)
        message.expected = 6
        _ = handle(message)
        Task {
            try? await Task.sleep(for: .seconds(6))
            _ = handle(Message(.push, id: Message.turtleID, detail: "I hatch after \(TurtleLook.Stage.hatchling.needs) finished jobs.", state: .success, ttl: 12))
        }
    }

    func changeLife(_ change: (inout TurtleLife) -> Void) {
        change(&life)
        life.save(to: Self.lifeFile)
    }

    var turtleReport: String {
        let hats = TurtleLook.Hat.allCases.map { hat in
            let goal = life.goal(for: hat)
            return "  \(life.has(hat) ? "✓" : " ") \(hat.rawValue.capitalized): \(goal.text)\(life.has(hat) ? "" : " (\(goal.count) so far)")"
        }
        return (["\(life.name): \(life.summary)", "Streak: \(life.streak) days, best \(life.bestStreak)", "Hats:"] + hats).joined(separator: "\n")
    }

    // MARK: Requests

    /// Shows a request, or returns nil when there is nothing to answer here.
    func ask(_ message: Message) -> Approval? {
        guard !board.isAnswered(message) else { return nil }
        let isScript = message.id?.hasPrefix(Message.questionPrefix) == true
        guard Settings.isOn(Settings.approvals) || isScript, let approval = board.ask(message) else {
            var push = message
            push.command = .push
            _ = handle(push)
            return nil
        }
        updateTimer()
        if Settings.opensNotch(for: .waiting) || isScript {
            whenItMatters(approval.activityID, stillTrue: { [weak self] in
                self?.approvals.contains { $0.id == approval.id } == true
            }, show: { [weak self] in
                self?.alertID = nil
                self?.showsApproval = true
                self?.playSound(for: .waiting)
                self?.closeAlert(after: 10)
            })
        }
        return approval
    }

    /// The first click counts.
    func decide(_ approval: Approval, _ decision: Decision) {
        guard decisions[approval.id] == nil else { return }
        decisions[approval.id] = decision
        grow(.answered)
    }

    func status(of id: Approval.ID) -> RequestStatus {
        guard approvals.contains(where: { $0.id == id }) else { return .gone }
        return decisions[id].map(RequestStatus.decided) ?? .open
    }

    func endRequest(_ id: Approval.ID, stillWaiting: Bool = false) {
        decisions[id] = nil
        board.end(id, stillWaiting: stillWaiting)
        if approvals.isEmpty { showsApproval = false }
    }

    // MARK: Fixing

    func canFix(_ activity: Activity) -> Bool {
        activity.fixLink != nil && NSWorkspace.shared.urlForApplication(withBundleIdentifier: Agent.claude.bundleID) != nil
    }

    /// Opens Claude in the project with the problem filled in. You still press Return there.
    func fix(_ activity: Activity) {
        if let link = activity.fixLink { NSWorkspace.shared.open(link) }
        dismiss(activity.id)
    }

    // MARK: Your actions

    /// `point` is measured from the top left of the open notch, or nil when the pointer is elsewhere.
    func point(at point: CGPoint?) {
        var id: String?
        if let point, presentation == .home {
            // Rows can be inside a card, so the smallest one counts.
            id = rowFrames.filter { $0.value.contains(point) }.min { $0.value.height < $1.value.height }?.key
        }
        if id != pointedID { pointedID = id }
    }

    func dismiss(_ id: String) {
        board.clear(id: id)
        updateTimer()
    }

    /// Goes to where the activity came from. A finished one has then been seen, so it is removed.
    func open(_ activity: Activity) {
        let configuration = NSWorkspace.OpenConfiguration()
        if let url = activity.url.flatMap(URL.init(string:)) {
            // Shows a downloaded file, and never runs it.
            if activity.isDownload, activity.finishedAt != nil {
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return dismiss(activity.id)
            }
            NSWorkspace.shared.open(url, configuration: configuration)
        } else if let app = activity.app,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
        if activity.finishedAt != nil { dismiss(activity.id) }
    }

    func openSession(of approval: Approval) {
        if let activity = activities.first(where: { $0.id == approval.activityID }) { open(activity) }
    }

    func applySettings() {
        walks = Settings.isOn(Settings.walk)
        if Settings.isOn(Settings.music) {
            media.start { [weak self] in self?.nowPlaying = $0 }
        } else {
            media.stop()
        }
        if Settings.isOn(Settings.downloads) {
            downloads.start { [weak self] in _ = self?.handle($0) }
        } else {
            downloads.stop()
        }
        if Settings.isOn(Settings.nextEvent) {
            nextEventReader.start { [weak self] in self?.nextEvent = $0 } onDenied: {
                if Settings.isOn(Settings.nextEvent) { Settings.toggle(Settings.nextEvent) }
            }
        } else {
            nextEventReader.stop()
        }
    }

    // MARK: Opening by itself

    private func alert(_ id: String, _ state: ActivityState) {
        // Nothing but what needs you or went wrong gets through a focus session.
        if state == .success, isFocusing { return }
        // A result isn't worth repeating in the app you are already using, but a question is.
        guard state == .waiting || !isInFront(id) else { return }
        whenItMatters(id, stillTrue: { [weak self] in
            guard let self else { return false }
            return activities.first { $0.id == id }?.state == state && !approvals.contains { $0.activityID == id }
        }, show: { [weak self] in
            self?.alertID = id
            self?.playSound(for: state)
            self?.closeAlert(after: id == Message.turtleID ? 7 : state == .success ? 2.5 : 4)
        })
    }

    /// Never opens for something that is over in a moment. In the app it came from you may be looking
    /// at it already, or at another session, so there it waits longer.
    private func whenItMatters(_ id: String, stillTrue: @escaping () -> Bool, show: @escaping () -> Void) {
        Task {
            try? await Task.sleep(for: .seconds(0.4))
            let start = Date()
            while stillTrue() {
                if !isInFront(id) || Date().timeIntervalSince(start) > 8 { return show() }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }

    private func isInFront(_ activityID: String) -> Bool {
        // A script's question can only be answered here, whatever is in front.
        guard !activityID.hasPrefix(Message.questionPrefix), let app = activities.first(where: { $0.id == activityID })?.app else { return false }
        return app == NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    private func closeAlert(after seconds: Double) {
        alertTask?.cancel()
        alertTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            alertID = nil
            showsApproval = false
        }
    }

    private func playSound(for state: ActivityState) {
        guard Settings.isOn(Settings.sounds) else { return }
        let name = switch state {
        case .waiting: "Ping"
        case .error: "Basso"
        case .success, .running: "Glass"
        }
        NSSound(named: name)?.play()
    }

    /// Only ticks while something is showing, so idle cost is zero.
    private func updateTimer() {
        saveTimers()
        if activities.isEmpty {
            pruneTimer?.invalidate()
            pruneTimer = nil
        } else if pruneTimer == nil {
            pruneTimer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    var next = self.board
                    next.prune()
                    if next != self.board { self.board = next }
                    self.ringTimers()
                    self.worklog.tick(next.activities)
                    if next.activities.isEmpty { self.worklog.save() }
                    self.updateTimer()
                }
            }
        }
    }
}
