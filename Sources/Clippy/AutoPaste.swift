import AppKit
import Carbon.HIToolbox

/// Presses ⌘V in the app in front. macOS only lets an app do that with a permission that has
/// had three names so far, and that also covers much more than pasting.
@MainActor
enum AutoPaste {
    /// macOS can keep giving the answer from launch, so a new permission may need a restart.
    static var isAllowed: Bool { CGPreflightPostEventAccess() }

    static var permissionHint: String {
        let place = if #available(macOS 27.3, *) {
            "System & App Protection Override, with Bypass System Protections"
        } else if #available(macOS 27, *) {
            "Device Control and Data Access"
        } else {
            "Accessibility"
        }
        return "Clippy can't paste for you yet. Allow it in System Settings under \(place), then reopen Clippy."
    }

    /// Puts Clippy on the list in System Settings, and opens that list.
    static func askForPermission() {
        // Before 27.3 this shows an alert with its own button to System Settings.
        let isAlreadyAllowed = CGRequestPostEventAccess()
        if #available(macOS 27.3, *), !isAlreadyAllowed { openSettings() }
    }

    static func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    /// Call after the history closed. Without the permission macOS ignores the key press, and
    /// the item is still on the clipboard.
    static func paste() {
        // The app in front needs a moment to get the keyboard back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            MainActor.assumeIsolated { pressCommandV() }
        }
    }

    private static func pressCommandV() {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: isDown)
            // Replaces whatever is still held down from picking the item, such as ⌥.
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }

    /// Opens Clippy again once this process is gone.
    static func reopenClippy() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = [
            "-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; open \"$1\"",
            String(getpid()), Bundle.main.bundlePath,
        ]
        do {
            try shell.run()
            NSApp.terminate(nil)
        } catch {
            NSSound.beep()
        }
    }
}
