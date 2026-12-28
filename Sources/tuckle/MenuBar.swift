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
        addSetting("Show Music", Settings.music, to: menu)
        addSetting("Show Next Event", Settings.nextEvent, to: menu)
        add("Open at Login", #selector(toggleLogin), isOn: LoginItem.isOn, to: menu)
        menu.addItem(.separator())
        add("Quit Tuckle", #selector(quit), to: menu)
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
