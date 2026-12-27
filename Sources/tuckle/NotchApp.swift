import AppKit
import Combine
import TuckleCore
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    static let maxOthers = 4
    static let maxRecent = 3
    static let openWidth: CGFloat = 430
    static let margin: CGFloat = 10
    static let wing: CGFloat = 84

    enum Decision {
        case allow(Bool)
        case answers([String: String])
    }

    enum Presentation: Equatable {
        case closed
        /// One line about something that just changed.
        case alert(Activity)
        case approval(Approval)
        /// Everything, while the pointer is over the notch.
        case home
    }

    @Published private(set) var store = ActivityStore()
    @Published var nowPlaying: NowPlaying?
    /// Oldest first and shown one at a time, so a new request can't slide under your click.
    @Published private(set) var approvals: [Approval] = []
    @Published var nextEvent: NextEventReader.Event?
    /// A full-screen app has the screen to itself unless something needs you.
    @Published var fullScreen = false
    @Published var hovering = false
    /// The row under the pointer. SwiftUI's onHover is unreliable in a window that is never active.
    @Published private(set) var pointedID: String?
    /// What opened the notch by itself: an activity or a request, until it closes again.
    @Published private var alertID: String?
    @Published private var showsApproval = false
    @Published var notch = CGSize(width: 185, height: 32)
    @Published var hasNotch = true

    let media = MediaHelper()
    private let nextEventReader = NextEventReader()
    /// Measured by the view once it knows what it shows.
    @Published var contentHeight: CGFloat = 0
    var rowFrames: [String: CGRect] = [:]
    private var decisions: [Approval.ID: Decision] = [:]
    private var alertTask: Task<Void, Never>?
    private var pruneTimer: Timer?

    var activities: [Activity] { store.activities }
    /// Everything but the one shown large.
    var others: [Activity] { Array(activities.filter { $0.id != current?.id }.prefix(Self.maxOthers)) }
    var hiddenCount: Int { max(0, activities.count - 1 - Self.maxOthers) }
    /// What the closed notch names: whatever needs you, otherwise whatever did something last.
    var current: Activity? {
        activities.first { $0.state == .waiting } ?? activities.max { $0.updatedAt < $1.updatedAt }
    }
    /// Results you may have missed. Anything still listed above isn't repeated.
    var recent: [Activity] {
        Array(store.finished.filter { old in !activities.contains { $0.id == old.id } }.prefix(Self.maxRecent))
    }
    var presentation: Presentation {
        if let approval = approvals.first, hovering || showsApproval { return .approval(approval) }
        if hovering { return .home }
        if let activity = activities.first(where: { $0.id == alertID }) { return .alert(activity) }
        return .closed
    }
    /// With nothing going on, the notch is just the notch.
    var showsWings: Bool {
        fullScreen ? activities.contains { $0.state == .waiting } : !activities.isEmpty
    }
    var width: CGFloat { notch.width + 2 * Self.wing }

    /// Size of the black shape. The window itself never resizes.
    var size: CGSize {
        guard presentation != .closed else {
            return CGSize(width: showsWings ? width : notch.width, height: notch.height)
        }
        return CGSize(width: Self.openWidth, height: notch.height + contentHeight)
    }

    func handle(_ message: Message) -> Reply {
        switch message.command {
        case .push:
            if store.push(message), let state = message.state, Settings.opensNotch(for: state) { alert(message.id ?? "default", seconds: state == .success ? 2.5 : 4) }
        case .ask:
            return Reply(error: "ask needs an open connection")
        case .clear:
            store.clear(id: message.id)
        case .list:
            return Reply(activities: activities)
        case .quit:
            // Leave time for the reply to reach the CLI.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.terminate(nil) }
        }
        updateTimer()
        return Reply()
    }

    /// Shows a request, or returns nil when it should only be answered in Claude.
    func ask(_ message: Message) -> Approval.ID? {
        var push = message
        push.command = .push
        guard Settings.isOn(Settings.approvals), let approval = Approval(message) else {
            _ = handle(push)
            return nil
        }
        _ = store.push(push) // without the usual alert, because the request itself says more
        updateTimer()
        approvals.append(approval)
        alertID = nil
        if Settings.opensNotch(for: .waiting) {
            whenNotInFront(approval.activityID, stillWaiting: { [weak self] in self?.approvals.contains { $0.id == approval.id } == true }) { [weak self] in
                self?.showsApproval = true
                self?.playSound(for: .waiting)
                self?.closeAlert(after: 10)
            }
        }
        return approval.id
    }

    /// `point` is measured from the top left of the open notch, or nil when the pointer is elsewhere.
    func point(at point: CGPoint?) {
        var id: String?
        if let point, presentation == .home { id = rowFrames.first { $0.value.contains(point) }?.key }
        if id != pointedID { pointedID = id }
    }

    func decide(_ approval: Approval, _ decision: Decision) { decisions[approval.id] = decision }

    func decision(for id: Approval.ID) -> Decision? { decisions[id] }

    /// Called once a request is answered, here or in Claude.
    func endAsk(_ id: Approval.ID) {
        decisions[id] = nil
        guard let index = approvals.firstIndex(where: { $0.id == id }) else { return }
        let activityID = approvals.remove(at: index).activityID
        if approvals.isEmpty { showsApproval = false }
        if activities.contains(where: { $0.id == activityID }), !approvals.contains(where: { $0.activityID == activityID }) {
            _ = handle(Message(.push, id: activityID, detail: "Working", state: .running))
        }
    }

    func dismiss(_ id: String) {
        store.clear(id: id)
        updateTimer()
    }

    /// Goes to where the activity came from. A finished one has then been seen, so it is removed.
    func open(_ activity: Activity) {
        let configuration = NSWorkspace.OpenConfiguration()
        if let url = activity.url.flatMap(URL.init(string:)) {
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
        applyMusicSetting()
        if Settings.isOn(Settings.nextEvent) {
            nextEventReader.start { [weak self] in self?.nextEvent = $0 } onDenied: {
                if Settings.isOn(Settings.nextEvent) { Settings.toggle(Settings.nextEvent) }
            }
        } else {
            nextEventReader.stop()
        }
    }

    private func applyMusicSetting() {
        if Settings.isOn(Settings.music) {
            media.start { [weak self] in self?.nowPlaying = $0 }
        } else {
            media.stop()
        }
    }

    private func alert(_ id: String, seconds: Double) {
        let state = activities.first { $0.id == id }?.state
        let show = { [weak self] in
            self?.alertID = id
            if let state { self?.playSound(for: state) }
            self?.closeAlert(after: seconds)
        }
        if state == .waiting {
            whenNotInFront(id, stillWaiting: { [weak self] in
                self?.approvals.isEmpty == true && self?.activities.first { $0.id == id }?.state == .waiting
            }, show)
        } else if !isInFront(id) {
            show()
        }
    }

    /// In the same app you may be looking at the question already, or at another session. So give it a moment first.
    private func whenNotInFront(_ id: String, stillWaiting: @escaping () -> Bool, _ show: @escaping () -> Void) {
        guard isInFront(id) else { return show() }
        Task {
            try? await Task.sleep(for: .seconds(8))
            if stillWaiting() { show() }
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

    /// No need to interrupt you about the app you are already using.
    private func isInFront(_ activityID: String) -> Bool {
        guard let app = activities.first(where: { $0.id == activityID })?.app else { return false }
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

    /// Only ticks while something is showing, so idle cost is zero.
    private func updateTimer() {
        if activities.isEmpty {
            pruneTimer?.invalidate()
            pruneTimer = nil
        } else if pruneTimer == nil {
            pruneTimer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    var next = self.store
                    next.prune()
                    if next.activities != self.store.activities { self.store = next }
                    self.updateTimer()
                }
            }
        }
    }
}

@MainActor
final class NotchApp {
    private static var shared: NotchApp?
    private static let windowSize = CGSize(width: 480, height: 620)

    private let model = NotchModel()
    private let panel: NSPanel
    /// Sits under the panel and notices the pointer arriving. Watching every mouse move would cost CPU all day.
    private let sensor: NSPanel
    private var modelChanges: AnyCancellable?
    private var hoverTimer: Timer?
    private var menuBar: MenuBar?

    static func start() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let notchApp = NotchApp()
        shared = notchApp
        let model = notchApp.model
        try TuckleSocket.serve { message, isConnected in
            guard message.command == .ask else { return onMain { model.handle(message) } }
            guard let id = onMain({ model.ask(message) }) else { return Reply() }
            // Claude Code ends the hook when you answer there, which closes the connection.
            var decision: NotchModel.Decision?
            while decision == nil, isConnected() {
                usleep(100_000)
                decision = onMain { model.decision(for: id) }
            }
            onMain { model.endAsk(id) }
            switch decision {
            case let .allow(allow): return Reply(allow: allow)
            case let .answers(answers): return Reply(answers: answers)
            case nil: return Reply()
            }
        }
        model.applySettings()
        notchApp.menuBar = MenuBar { model.applySettings() }
        notchApp.watchFullScreen()
        app.run()
    }

    private nonisolated static func onMain<T>(_ body: @MainActor () -> T) -> T {
        DispatchQueue.main.sync { MainActor.assumeIsolated { body() } }
    }

    private init() {
        panel = Self.makePanel(level: .mainMenu + 3)
        panel.ignoresMouseEvents = true
        sensor = Self.makePanel(level: .mainMenu + 2)
        sensor.backgroundColor = NSColor.black.withAlphaComponent(0.01) // fully clear windows get no events
        let host = FirstClickHostingView(rootView: NotchView(model: model))
        host.sizingOptions = []
        panel.contentView = host

        place()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        sensor.contentView = HoverView { [weak self] in self?.updateHover() }
        // objectWillChange fires before the change, so look again once it has happened.
        modelChanges = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.updateSensor() }
        }
        updateSensor()
    }

    private static func makePanel(level: NSWindow.Level) -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: windowSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        return panel
    }

    private func watchFullScreen() {
        let check: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.updateFullScreen() }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main, using: check)
        }
        updateFullScreen()
    }

    /// The menu bar's own window is off screen while a full-screen app is showing.
    private func updateFullScreen() {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let hidden = !windows.contains {
            $0[kCGWindowLayer as String] as? Int == menuBarLevel && $0[kCGWindowOwnerName as String] as? String == "Window Server"
        }
        if hidden != model.fullScreen { model.fullScreen = hidden }
    }

    /// Keeps the sensor exactly as big as the black shape.
    private func updateSensor() {
        let frame = shapeFrame
        guard sensor.frame != frame || !sensor.isVisible else { return }
        sensor.setFrame(frame, display: true)
        sensor.orderFrontRegardless()
        updateHover() // the shape may have grown under a pointer that isn't moving
    }

    private var shapeFrame: CGRect {
        CGRect(x: panel.frame.midX - model.size.width / 2, y: panel.frame.maxY - model.size.height,
               width: model.size.width, height: model.size.height)
    }

    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
        else { return }
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notch = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else {
            model.hasNotch = false
            model.notch = CGSize(width: 160, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
        }
        panel.setFrame(CGRect(x: screen.frame.midX - Self.windowSize.width / 2,
                              y: screen.frame.maxY - Self.windowSize.height,
                              width: Self.windowSize.width, height: Self.windowSize.height), display: true)
    }

    private func updateHover(dwelled: Bool = false) {
        var shape = shapeFrame
        shape.size.height += 1 // the pointer can sit exactly on the screen edge
        let inside = shape.contains(NSEvent.mouseLocation)
        let mouse = NSEvent.mouseLocation
        model.point(at: inside ? CGPoint(x: mouse.x - shape.minX, y: panel.frame.maxY - mouse.y) : nil)
        guard inside != model.hovering else { return }
        // Wait a moment before opening, so passing over the notch on the way to a menu does nothing.
        if inside, model.presentation == .closed, !dwelled {
            hoverTimer?.invalidate()
            hoverTimer = .scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateHover(dwelled: true) }
            }
            return
        }
        model.hovering = inside
        panel.ignoresMouseEvents = !inside

        // The panel takes the pointer from the sensor while it is open, so poll for the exit.
        hoverTimer?.invalidate()
        hoverTimer = inside ? .scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        } : nil
    }
}

private final class HoverView: NSView {
    private let entered: () -> Void

    init(entered: @escaping () -> Void) {
        self.entered = entered
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { entered() }
}

/// The app is never active, so buttons have to respond to the first click.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
}
