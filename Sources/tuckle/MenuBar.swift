import AppKit
import TuckleCore

@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: NotchModel
    private let onChange: () -> Void

    init(model: NotchModel, onChange: @escaping () -> Void) {
        self.model = model
        self.onChange = onChange
        super.init()
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Tuckle")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    /// Rebuilt each time it opens, so the ticks always match the current settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(model.isFocusing ? "Stop Focusing" : "Focus for 25 Minutes", #selector(toggleFocus), to: menu)
        menu.addItem(timerItem())
        menu.addItem(turtleItem())
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Open the notch when"))
        addSetting("Something finishes", Settings.openOnSuccess, to: menu)
        addSetting("Something fails", Settings.openOnError, to: menu)
        addSetting("Something needs you", Settings.openOnWaiting, to: menu)
        menu.addItem(.separator())
        addSetting("Approve Claude Requests Here", Settings.approvals, to: menu)
        addSetting("Follow CI After a Push", Settings.ci, to: menu)
        addSetting("Play Sounds", Settings.sounds, to: menu)
        addSetting("Let the Turtle Walk", Settings.walk, to: menu)
        addSetting("Show Downloads", Settings.downloads, to: menu)
        addSetting("Show Music", Settings.music, to: menu)
        addSetting("Show Next Event", Settings.nextEvent, to: menu)
        add("Open at Login", #selector(toggleLogin), isOn: LoginItem.isOn, to: menu)
        menu.addItem(.separator())
        add("Quit Tuckle", #selector(quit), to: menu)
    }

    private func timerItem() -> NSMenuItem {
        let menu = NSMenu()
        for minutes in [5, 10, 15, 30, 60] { add("\(minutes) Minutes", #selector(startTimer), to: menu).tag = minutes }
        if !model.timers.isEmpty {
            menu.addItem(.separator())
            add("Stop", #selector(stopTimers), to: menu)
        }
        let item = NSMenuItem(title: "Timer", action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @objc private func startTimer(_ sender: NSMenuItem) { model.startTimer("Timer", seconds: Double(sender.tag) * 60) }
    @objc private func stopTimers() { model.stopTimers() }

    private func turtleItem() -> NSMenuItem {
        let life = model.life, menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: life.summary))
        add("Name Him…", #selector(nameTurtle), to: menu)
        add("Copy a Picture of Him", #selector(copyPicture), to: menu)
        menu.addItem(.sectionHeader(title: "Hat"))
        add("None", #selector(wearHat), isOn: life.hat == nil, to: menu)
        for hat in TurtleLook.Hat.allCases {
            let item = add(hat.rawValue.capitalized, #selector(wearHat), isOn: life.hat == hat, to: menu)
            item.representedObject = hat.rawValue
            lock(item, unless: life.has(hat), life.goal(for: hat))
        }
        menu.addItem(.sectionHeader(title: "Shell"))
        for shell in TurtleLook.Shell.allCases {
            let item = add(shell.rawValue.capitalized, #selector(wearShell), isOn: life.shell == shell, to: menu)
            item.representedObject = shell.rawValue
            lock(item, unless: life.has(shell), life.goal(for: shell))
        }
        let item = NSMenuItem(title: "Your Turtle", action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private func lock(_ item: NSMenuItem, unless earned: Bool, _ goal: (count: Int, of: Int, text: String)) {
        guard !earned else { return }
        item.isEnabled = false
        item.title += "  –  \(goal.text), \(goal.count) so far"
    }

    @objc private func wearHat(_ sender: NSMenuItem) {
        let hat = (sender.representedObject as? String).flatMap(TurtleLook.Hat.init)
        model.changeLife { $0.wear(hat: hat) }
    }

    @objc private func wearShell(_ sender: NSMenuItem) {
        guard let shell = (sender.representedObject as? String).flatMap(TurtleLook.Shell.init) else { return }
        model.changeLife { $0.wear(shell: shell) }
    }

    @objc private func copyPicture() { Portrait.copy(model.life) }

    @objc private func nameTurtle() {
        let alert = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = model.life.name
        alert.messageText = "What’s his name?"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)
        if !name.isEmpty { model.changeLife { $0.name = String(name) } }
    }

    private func addSetting(_ title: String, _ key: String, to menu: NSMenu) {
        add(title, #selector(toggleSetting), isOn: Settings.isOn(key), to: menu).representedObject = key
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, isOn: Bool = false, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        menu.addItem(item)
        return item
    }

    @objc private func toggleFocus() {
        if model.isFocusing { model.dismiss(Message.focusID) } else { model.startFocus(seconds: 1500) }
    }

    @objc private func toggleSetting(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Settings.toggle(key)
        onChange()
    }

    @objc private func toggleLogin() {
        do {
            try LoginItem.set(!LoginItem.isOn)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
