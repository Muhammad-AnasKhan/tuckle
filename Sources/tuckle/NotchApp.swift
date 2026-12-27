import AppKit
import Combine
import TuckleCore
import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    static let maxRows = 5
    static let maxRecent = 3
    static let rowHeight: CGFloat = 34
    static let quietRowHeight: CGFloat = 26
    static let mediaHeight: CGFloat = 54
    static let overflowHeight: CGFloat = 20
    static let dividerHeight: CGFloat = 13
    static let wing: CGFloat = 84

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
    private var decisions: [Approval.ID: Bool] = [:]
    private var alertTask: Task<Void, Never>?
    private var pruneTimer: Timer?

    var activities: [Activity] { store.activities }
    var visibleRows: [Activity] { Array(activities.prefix(Self.maxRows)) }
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
    /// The same closed and open, so the notch only ever moves down.
    var width: CGFloat { notch.width + 2 * Self.wing }

    /// Size of the black shape. The window itself never resizes.
    var size: CGSize {
        switch presentation {
        case .closed:
            return CGSize(width: showsWings ? width : notch.width, height: notch.height)
        case .alert:
            return CGSize(width: width, height: notch.height + Self.rowHeight + 6)
        case let .approval(approval):
            return CGSize(width: width, height: notch.height + ApprovalCard.height(for: approval, width: width))
        case .home:
            var height = CGFloat(max(1, visibleRows.count)) * Self.rowHeight
            if !recent.isEmpty { height += Self.dividerHeight + CGFloat(recent.count) * Self.quietRowHeight }
            if nextEvent != nil { height += Self.dividerHeight + Self.quietRowHeight }
            if nowPlaying != nil { height += Self.mediaHeight }
            if activities.count > Self.maxRows { height += Self.overflowHeight }
            return CGSize(width: width, height: notch.height + height + 8)
        }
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
        _ = handle(push)
        guard Settings.isOn(Settings.approvals), let approval = Approval(message) else { return nil }
        approvals.append(approval)
        alertID = nil // the request itself says more than the alert would
        if Settings.opensNotch(for: .waiting), !isInFront(approval.activityID) {
            showsApproval = true
            closeAlert(after: 10)
        }
        return approval.id
    }

    /// `y` is the pointer's distance from the top of the notch, or nil when it is elsewhere.
    func point(at y: CGFloat?) {
        var id: String?
        if let y, presentation == .home {
            let row = Int(((y - notch.height - (nowPlaying == nil ? 0 : Self.mediaHeight)) / Self.rowHeight).rounded(.down))
            if visibleRows.indices.contains(row) { id = visibleRows[row].id }
        }
        if id != pointedID { pointedID = id }
    }

    func decide(_ approval: Approval, allow: Bool) { decisions[approval.id] = allow }

    func decision(for id: Approval.ID) -> Bool? { decisions[id] }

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
        guard !isInFront(id) else { return }
        alertID = id
        closeAlert(after: seconds)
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
    private static let windowSize = CGSize(width: 480, height: 500)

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
            var decision: Bool?
            while decision == nil, isConnected() {
                usleep(100_000)
                decision = onMain { model.decision(for: id) }
            }
            onMain { model.endAsk(id) }
            return Reply(allow: decision)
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
        model.point(at: inside ? panel.frame.maxY - NSEvent.mouseLocation.y : nil)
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
