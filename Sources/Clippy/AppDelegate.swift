import AppKit
import ClippyCore
import ServiceManagement
import UniformTypeIdentifiers

enum StartAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let client = PasteboardClient()
    private let store = HistoryStore(directory: AppDelegate.dataDirectory)
    private let ignoredApps = IgnoredApps()
    private lazy var monitor = ClipboardMonitor(
        client: client,
        store: store,
        ignoredApps: ignoredApps,
        activeApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    )
    private lazy var browser = HistoryBrowser(store: store)
    private lazy var panel = HistoryPanel(
        browser: browser,
        onCopy: { [weak self] in self?.copy($0) },
        onShowMenu: { [weak self] in self?.showOptions() },
        onStartAtLogin: { [weak self] in self?.toggleStartAtLogin() }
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
            button.image = .menuBarClipboard
            button.toolTip = "Clippy: clipboard history"
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        monitor.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppChanged),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    @objc private func activeAppChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        monitor.activeAppDidChange(to: app?.bundleIdentifier)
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
        trace.notice("options start")
        defer { trace.notice("options end") }
        let menu = NSMenu()
        menu.addItem(withTitle: "Pause Recording", action: #selector(togglePaused), keyEquivalent: "")
        let ignored = menu.addItem(withTitle: "Ignored Apps", action: nil, keyEquivalent: "")
        ignored.submenu = makeIgnoredAppsMenu()
        menu.addItem(withTitle: "Start at Login", action: #selector(toggleStartAtLogin), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear History…", action: #selector(clearHistory), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Clippy", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate) {
            item.target = self
        }
        trace.notice("options built")
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// The app in front, then the ignored apps that are installed, then a way to pick any other.
    private func makeIgnoredAppsMenu() -> NSMenu {
        let menu = NSMenu()
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
           id != Bundle.main.bundleIdentifier, !ignoredApps.contains(id) {
            menu.addItem(appMenuItem("Ignore \(app.localizedName ?? id)", id: id, icon: app.icon))
            menu.addItem(.separator())
        }
        let installed = ignoredApps.bundleIDs.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { (id: id, url: $0) }
        }
        for app in installed {
            let name = FileManager.default.displayName(atPath: app.url.path)
            let item = appMenuItem(name, id: app.id, icon: NSWorkspace.shared.icon(forFile: app.url.path))
            item.state = .on
            menu.addItem(item)
        }
        if !installed.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Choose App…", action: #selector(chooseIgnoredApp), keyEquivalent: "").target = self
        return menu
    }

    private func appMenuItem(_ title: String, id: String, icon: NSImage?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(toggleIgnoredApp), keyEquivalent: "")
        item.target = self
        item.representedObject = id
        let icon = icon?.copy() as? NSImage
        icon?.size = NSSize(width: 16, height: 16)
        item.image = icon
        return item
    }

    @objc private func toggleIgnoredApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        trace.notice("toggle ignored")
        monitor.check()
        if ignoredApps.contains(id) { ignoredApps.remove(id) } else { ignoredApps.add(id) }
    }

    @objc private func chooseIgnoredApp() {
        panel.close()
        let picker = NSOpenPanel()
        picker.message = "Choose apps whose copies Clippy shouldn't record."
        picker.prompt = "Ignore"
        picker.allowedContentTypes = [.application]
        picker.allowsMultipleSelection = true
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate()
        guard picker.runModal() == .OK else { return }
        for url in picker.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { ignoredApps.add(id) }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(togglePaused):
            menuItem.state = monitor.isPaused ? .on : .off
        case #selector(toggleStartAtLogin):
            trace.notice("validate start")
            defer { trace.notice("validate end") }
            menuItem.state = StartAtLogin.isEnabled ? .on : .off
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

    @objc private func toggleStartAtLogin() {
        do {
            if StartAtLogin.isEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
                // Someone who switched Clippy off in System Settings has to switch it back on there.
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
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
