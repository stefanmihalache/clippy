import AppKit
import ClippyCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let client = PasteboardClient()
    private let store = HistoryStore(directory: AppDelegate.dataDirectory)
    private lazy var monitor = ClipboardMonitor(client: client, store: store)
    private lazy var browser = HistoryBrowser(store: store)
    private lazy var panel = HistoryPanel(
        browser: browser,
        onCopy: { [weak self] in self?.copy($0) },
        onShowMenu: { [weak self] in self?.showOptions() }
    )
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    /// `CLIPPY_DATA_DIR` keeps test runs away from the real history.
    private static var dataDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["CLIPPY_DATA_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL.applicationSupportDirectory.appendingPathComponent("Clippy", isDirectory: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Clippy")
            button.toolTip = "Clippy: clipboard history"
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        monitor.start()
    }

    /// Opening the app again while it runs shows the history.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let button = statusItem.button { panel.show(below: button) }
        return false
    }

    @objc private func statusItemClicked() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            panel.close()
            showOptions()
        } else {
            panel.toggle(below: button)
        }
    }

    private func copy(_ item: HistoryItem) {
        guard let payload = store.payload(for: item.id) else {
            NSSound.beep()
            return
        }
        panel.close()
        // The monitor sees this as a new copy, which moves the item to the top.
        client.write(payload)
    }

    // MARK: - Options menu

    private func showOptions() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Pause Recording", action: #selector(togglePaused), keyEquivalent: "")
        menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear History…", action: #selector(clearHistory), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Clippy", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        for item in menu.items where item.action != #selector(NSApplication.terminate) {
            item.target = self
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(togglePaused):
            menuItem.state = monitor.isPaused ? .on : .off
        case #selector(toggleLaunchAtLogin):
            menuItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        case #selector(clearHistory):
            return store.items.contains { !$0.isPinned }
        default:
            break
        }
        return true
    }

    @objc private func togglePaused() {
        // Settle anything copied before the switch, under the old setting.
        monitor.check()
        monitor.isPaused.toggle()
        statusItem.button?.appearsDisabled = monitor.isPaused
        statusItem.button?.toolTip = monitor.isPaused ? "Clippy: paused" : "Clippy: clipboard history"
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled:
                try SMAppService.mainApp.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try SMAppService.mainApp.register()
            }
        } catch {
            panel.close()
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }

    @objc private func clearHistory() {
        panel.close()
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "Pinned items stay. This can't be undone."
        alert.addButton(withTitle: "Clear").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { store.clear() }
    }

    /// Never visible, but without it ⌘V, ⌘A and friends don't work in the search field.
    private func makeMainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")

        let main = NSMenu()
        main.addItem(NSMenuItem()) // macOS reserves the first menu for the app itself.
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}
