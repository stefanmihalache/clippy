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
    private lazy var store = Self.openStore()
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
        onCopy: { [weak self] in self?.pick($0, withOption: $1) },
        onShowMenu: { [weak self] in self?.showOptions() },
        onStartAtLogin: { [weak self] in self?.toggleStartAtLogin() },
        onAutoPaste: { [weak self] in self?.toggleAutoPaste() }
    )
    private lazy var shortcut = GlobalShortcut { [weak self] in self?.shortcutPressed() }
    private var autoClearTimer: Timer?
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    /// `CLIPPY_DATA_DIR` keeps test runs away from the real history.
    private static var dataDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["CLIPPY_DATA_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL.applicationSupportDirectory.appendingPathComponent("Clippy", isDirectory: true)
    }

    /// Never replaces a history it can't decrypt without asking. That happens after moving to a
    /// new Mac, or when someone denies access to the keychain.
    private static func openStore() -> HistoryStore {
        do {
            return HistoryStore(directory: dataDirectory, key: try HistoryKey.load(in: dataDirectory))
        } catch {
            let alert = NSAlert()
            alert.messageText = "Clippy can't unlock your history"
            alert.informativeText = """
            It is encrypted for the Mac it was made on. You can start a new one, and the old files are kept.

            \(error.localizedDescription)
            """
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Start New History")
            NSApp.activate()
            guard alert.runModal() == .alertSecondButtonReturn else { exit(0) }
        }
        do {
            try HistoryKey.setAside(in: dataDirectory)
            return HistoryStore(directory: dataDirectory, key: try HistoryKey.load(in: dataDirectory))
        } catch {
            NSAlert(error: error).runModal()
            exit(1)
        }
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
        shortcut.start()
        startAutoClear()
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
        if let button = statusItem.button {
            clearExpired()
            panel.show(below: button)
        }
        return false
    }

    private func shortcutPressed() {
        // An alert or the app picker is waiting for an answer.
        guard NSApp.modalWindow == nil, let button = statusItem.button else { return }
        clearExpired()
        panel.toggleCentered(icon: button)
    }

    @objc private func statusItemClicked() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            panel.close()
            showOptions()
        } else {
            clearExpired()
            panel.toggle(below: button)
        }
    }

    private func pick(_ item: HistoryItem, withOption isOptionDown: Bool) {
        guard monitor.copy(item, asPlainText: Preferences.plainText != isOptionDown) else { return NSSound.beep() }
        panel.close()
        if Preferences.autoPaste { AutoPaste.paste() }
    }

    // MARK: - Auto-clear

    /// Opening the history clears too. The timer covers histories that stay closed.
    private func startAutoClear() {
        clearExpired()
        let timer = Timer(timeInterval: 10 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearExpired() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        autoClearTimer = timer
    }

    /// Leaves an open history alone, so items don't vanish while someone is choosing.
    private func clearExpired() {
        guard let cutoff = AutoClear.saved().cutoff(), !panel.isVisible else { return }
        store.removeExpired(before: cutoff)
    }

    // MARK: - Options menu

    private func showOptions() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Pause Recording", action: #selector(togglePaused), keyEquivalent: "")
        let ignored = menu.addItem(withTitle: "Ignored Apps", action: nil, keyEquivalent: "")
        ignored.submenu = makeIgnoredAppsMenu()
        menu.addItem(withTitle: "Paste Without Formatting", action: #selector(togglePlainText), keyEquivalent: "")
        menu.addItem(withTitle: "Paste Automatically", action: #selector(toggleAutoPaste), keyEquivalent: "")
        menu.addItem(withTitle: "Shortcut", action: nil, keyEquivalent: "").submenu = makeShortcutMenu()
        menu.addItem(withTitle: "Auto-Clear", action: nil, keyEquivalent: "").submenu = makeAutoClearMenu()
        menu.addItem(withTitle: "Start at Login", action: #selector(toggleStartAtLogin), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear History…", action: #selector(clearHistory), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Clippy", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate) {
            item.target = self
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func makeShortcutMenu() -> NSMenu {
        let menu = NSMenu()
        for choice in ShortcutChoice.allCases {
            let item = menu.addItem(withTitle: choice.title, action: #selector(changeShortcut), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == shortcut.choice ? .on : .off
        }
        return menu
    }

    @objc private func changeShortcut(_ sender: NSMenuItem) {
        guard let choice = (sender.representedObject as? String).flatMap({ ShortcutChoice(rawValue: $0) }) else { return }
        guard !shortcut.change(to: choice) else { return }
        panel.close()
        let alert = NSAlert()
        alert.messageText = "\(choice.title) isn't available"
        alert.informativeText = "macOS or another app may be using it. Try a different shortcut."
        NSApp.activate()
        alert.runModal()
    }

    private func makeAutoClearMenu() -> NSMenu {
        let menu = NSMenu()
        for period in AutoClear.allCases {
            let item = menu.addItem(withTitle: period.title, action: #selector(changeAutoClear), keyEquivalent: "")
            item.target = self
            item.tag = period.rawValue
            item.state = period == AutoClear.saved() ? .on : .off
        }
        return menu
    }

    @objc private func changeAutoClear(_ sender: NSMenuItem) {
        guard let period = AutoClear(rawValue: sender.tag) else { return }
        panel.close()
        if let cutoff = period.cutoff() {
            let count = store.expiredItems(before: cutoff).count
            if count > 0, !confirmAutoClear(count: count) { return }
        }
        period.save()
        clearExpired()
    }

    private func confirmAutoClear(count: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Delete 1 older item now?" : "Delete \(count) older items now?"
        alert.informativeText = "They are already past the time you picked. Pinned items stay. This can't be undone."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The app in front, then the ignored apps that are installed, then a way to pick any other.
    private func makeIgnoredAppsMenu() -> NSMenu {
        let menu = NSMenu()
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
           id != Bundle.main.bundleIdentifier, !ignoredApps.contains(id) {
            menu.addItem(appMenuItem("Ignore \(app.localizedName ?? id)", id: id))
            menu.addItem(.separator())
        }
        let installed = ignoredApps.bundleIDs.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { (id: id, url: $0) }
        }
        for app in installed {
            let name = FileManager.default.displayName(atPath: app.url.path)
            let item = appMenuItem(name, id: app.id)
            item.state = .on
            menu.addItem(item)
        }
        if !installed.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Choose App…", action: #selector(chooseIgnoredApp), keyEquivalent: "").target = self
        return menu
    }

    /// No app icons: the first time, macOS can take many seconds to draw one, and the menu would wait.
    private func appMenuItem(_ title: String, id: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(toggleIgnoredApp), keyEquivalent: "")
        item.target = self
        item.representedObject = id
        return item
    }

    @objc private func toggleIgnoredApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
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
        case #selector(togglePlainText):
            menuItem.state = Preferences.plainText ? .on : .off
        case #selector(toggleAutoPaste):
            menuItem.state = Preferences.autoPaste ? .on : .off
        case #selector(toggleStartAtLogin):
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

    @objc private func togglePlainText() {
        Preferences.plainText.toggle()
    }

    @objc private func toggleAutoPaste() {
        Preferences.autoPaste.toggle()
        UserDefaults.standard.set(true, forKey: Preferences.answeredAutoPasteKey)
        guard Preferences.autoPaste, !AutoPaste.isAllowed else { return }
        panel.close() // It would cover the alert.
        AutoPaste.askForPermission()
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

private extension AutoClear {
    var title: String {
        switch self {
        case .never: "Never"
        case .day: "After a Day"
        case .week: "After a Week"
        case .month: "After a Month"
        }
    }
}
