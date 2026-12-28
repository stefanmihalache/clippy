import Foundation

/// Watches the clipboard. macOS has no change notification, so this compares a
/// counter twice a second and only reads the contents when it moves.
@MainActor
public final class ClipboardMonitor {
    /// While paused, copies are skipped for good; they aren't picked up on resume.
    public var isPaused = false

    private let client: PasteboardClient
    private let store: HistoryStore
    private let ignoredApps: IgnoredApps
    private var activeApp: String?
    private var lastChangeCount: Int
    private var timer: Timer?

    /// `activeApp` is the bundle identifier of the app in front.
    public init(client: PasteboardClient, store: HistoryStore, ignoredApps: IgnoredApps, activeApp: String?) {
        self.client = client
        self.store = store
        self.ignoredApps = ignoredApps
        self.activeApp = activeApp
        lastChangeCount = client.changeCount
    }

    public func start() {
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Call when another app comes to the front. macOS doesn't say who made a copy, so it is
    /// credited to the app in front. Checking before the switch means that copying a password
    /// and quickly changing apps doesn't credit it to the wrong one.
    public func activeAppDidChange(to bundleID: String?) {
        check()
        activeApp = bundleID
    }

    public func check() {
        let changeCount = client.changeCount
        guard changeCount != lastChangeCount else { return }
        let isIgnored = isPaused || activeApp.map(ignoredApps.contains) ?? false
        // Apps first clear the clipboard and then fill it, and only clearing moves the counter.
        // Caught in between, leave the change for the next check instead of missing the copy.
        if !isIgnored && client.isEmpty { return }
        lastChangeCount = changeCount
        guard !isIgnored, let clip = client.read() else { return }
        store.add(clip)
    }
}
