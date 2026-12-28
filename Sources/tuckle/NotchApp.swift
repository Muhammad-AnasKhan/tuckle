import AppKit
import Combine
import TuckleCore
import SwiftUI

@MainActor
final class NotchApp {
    private static var shared: NotchApp?
    private static let windowSize = CGSize(width: 480, height: 620)
    /// Runs without showing anything, for tests.
    private static let isHidden = ProcessInfo.processInfo.environment["TUCKLE_HIDDEN"] != nil

    private let model = NotchModel()
    private let panel: NotchPanel
    /// Sits under the panel and notices the pointer arriving. Watching every mouse move would cost CPU all day.
    private let sensor: NotchPanel
    /// The strip under the menu bar that the turtle walks along
    private let walk: NotchPanel
    private var modelChanges: AnyCancellable?
    private var replies: AnyCancellable?
    private var hoverTimer: Timer?
    private var menuBar: MenuBar?

    static func start() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let notchApp = NotchApp()
        shared = notchApp
        let model = notchApp.model
        try TuckleSocket.serve { message, isConnected in
            switch message.command {
            case .ask: return answer(message, model, isConnected)
            case .reply:
                guard let id = message.id else { return Reply() }
                let waiter = onMain { model.waitForReply(to: id) }
                let text = waiter.wait(isConnected: isConnected)
                onMain { model.forget(waiter, for: id) }
                return Reply(text: text)
            default: return onMain { model.handle(message) }
            }
        }
        if !isHidden {
            model.applySettings()
            notchApp.menuBar = MenuBar(model: model) { model.applySettings() }
            notchApp.watchFullScreen()
        }
        app.run()
    }

    /// Keeps the agent's hook waiting until its request is answered, here or in the agent itself.
    private nonisolated static func answer(_ message: Message, _ model: NotchModel, _ isConnected: () -> Bool) -> Reply {
        guard let approval = onMain({ model.ask(message) }) else { return Reply() }
        let askedAt = Date()
        var watch = RequestWatch(approval, agentPID: message.pid, askedAt: askedAt)
        var nextLook = askedAt
        // In a terminal, the agent ends the hook when you answer there, which closes the connection.
        while isConnected() {
            switch onMain({ model.status(of: approval.id) }) {
            case .open: break
            case .gone:
                onMain { model.endRequest(approval.id) } // it ended by itself, so only tidy up
                return Reply()
            case let .decided(decision):
                onMain { model.endRequest(approval.id) }
                switch decision {
                case let .allow(allow): return Reply(allow: allow)
                case let .answers(answers): return Reply(answers: answers)
                }
            }
            if Date() >= nextLook {
                if watch.isAnswered() { break }
                nextLook = Date() + 0.5
            }
            if Date().timeIntervalSince(askedAt) > Double(Approval.timeLimit) {
                onMain { model.endRequest(approval.id, stillWaiting: true) }
                return Reply()
            }
            usleep(100_000)
        }
        onMain { model.endRequest(approval.id) }
        return Reply()
    }

    private nonisolated static func onMain<T>(_ body: @MainActor () -> T) -> T {
        DispatchQueue.main.sync { MainActor.assumeIsolated { body() } }
    }

    private init() {
        panel = Self.makePanel(level: .mainMenu + 3)
        panel.ignoresMouseEvents = true
        sensor = Self.makePanel(level: .mainMenu + 2)
        sensor.backgroundColor = NSColor.black.withAlphaComponent(0.01) // fully clear windows get no events
        walk = Self.makePanel(level: .mainMenu + 1)
        walk.ignoresMouseEvents = true
        walk.contentView = WalkView(frame: .zero)
        let host = FirstClickHostingView(rootView: NotchView(model: model))
        host.sizingOptions = []
        panel.contentView = host

        place()
        guard !Self.isHidden else { return }
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        sensor.contentView = HoverView { [weak self] in self?.updateHover() }
        // objectWillChange fires before the change, so look again once it has happened.
        modelChanges = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateSensor()
                self?.updateWalk()
            }
        }
        // Typing needs the keyboard, which the notch otherwise never takes from the app you are in.
        replies = model.$replyingTo.map { $0 != nil }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] isReplying in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.panel.takesKeyboard = isReplying
                if isReplying { self.panel.makeKey() } else if self.panel.isKeyWindow { self.panel.orderFrontRegardless(); self.panel.resignKey() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.cancelReply() } // you clicked elsewhere, and the draft is kept
        }
        updateSensor()
    }

    private static func makePanel(level: NSWindow.Level) -> NotchPanel {
        let panel = NotchPanel(contentRect: CGRect(origin: .zero, size: windowSize),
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

    /// Only there while someone is walking, so it costs nothing otherwise.
    private func updateWalk() {
        let walkers = model.walkers
        (walk.contentView as? WalkView)?.show(walkers)
        if walkers.isEmpty {
            walk.orderOut(nil)
        } else if !walk.isVisible {
            walk.orderFrontRegardless()
        }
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
        // From the left edge to the notch, with his feet on the line below the menu bar
        let height = WalkView.turtleHeight + 1
        walk.setFrame(CGRect(x: screen.frame.minX, y: screen.frame.maxY - model.notch.height - height,
                             width: screen.frame.width / 2 - model.notch.width / 2 - 6, height: height), display: true)
    }

    private func updateHover(dwelled: Bool = false) {
        var shape = shapeFrame
        shape.size.height += 1 // the pointer can sit exactly on the screen edge
        if model.hovering { shape = shape.insetBy(dx: -6, dy: -6) } // a small slip shouldn't close it
        let inside = shape.contains(NSEvent.mouseLocation)
        let mouse = NSEvent.mouseLocation
        model.point(at: inside ? CGPoint(x: mouse.x - shapeFrame.minX, y: panel.frame.maxY - mouse.y) : nil)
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

/// Only becomes the key window while you type a reply.
private final class NotchPanel: NSPanel {
    var takesKeyboard = false
    override var canBecomeKey: Bool { takesKeyboard }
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
