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
    private var lastChangeCount: Int {
        didSet { failedReads = 0 }
    }
    private var failedReads = 0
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

    /// Puts a history item back on the clipboard and moves it to the top. Returns false if its
    /// contents can't be read. This doesn't count as a new copy: recording a plain text one
    /// would replace the saved item and lose its formatting.
    public func copy(_ item: HistoryItem, asPlainText: Bool) -> Bool {
        guard let payload = store.payload(for: item.id) else { return false }
        check()
        lastChangeCount = client.write(asPlainText ? payload.withoutFormatting : payload)
        store.moveToTop(item.id)
        return true
    }

    public func check() {
        let changeCount = client.changeCount
        guard changeCount != lastChangeCount else { return }
        if isPaused || activeApp.map(ignoredApps.contains) ?? false {
            lastChangeCount = changeCount
        } else if let clip = client.read() {
            lastChangeCount = changeCount
            store.add(clip)
        } else {
            // Apps first clear the clipboard and then fill it, and only clearing moves the counter.
            // Caught in between, there is nothing to read yet, so try a few more times.
            failedReads += 1
            if failedReads >= 4 || !client.canReadAgain { lastChangeCount = changeCount }
        }
    }
}
