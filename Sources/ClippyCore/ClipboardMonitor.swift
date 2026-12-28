import Foundation

/// Watches the clipboard. macOS has no change notification, so this compares a
/// counter twice a second and only reads the contents when it moves.
@MainActor
public final class ClipboardMonitor {
    /// While paused, copies are skipped for good; they aren't picked up on resume.
    public var isPaused = false

    private let client: PasteboardClient
    private let store: HistoryStore
    private var lastChangeCount: Int
    private var timer: Timer?

    public init(client: PasteboardClient, store: HistoryStore) {
        self.client = client
        self.store = store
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

    public func check() {
        let changeCount = client.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        guard !isPaused, let clip = client.read() else { return }
        store.add(clip)
    }
}
