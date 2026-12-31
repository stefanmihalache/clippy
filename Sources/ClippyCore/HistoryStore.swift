import Combine
import Foundation
import os

/// The clipboard history, saved to a private folder on this Mac.
///
/// `index.json` lists the items and stays in memory. Each item's payload is its
/// own file in `items/`, so large images don't sit in RAM.
@MainActor
public final class HistoryStore: ObservableObject {
    /// Pinned items first, then newest first.
    @Published public private(set) var items: [HistoryItem] = []

    /// How many unpinned items to keep. Pinned items don't count.
    public let limit: Int

    private let indexURL: URL
    private let payloadsURL: URL
    private let logger = Logger(subsystem: "io.github.stefanmihalache.clippy", category: "history")

    public init(directory: URL, limit: Int = 200) {
        self.limit = limit
        indexURL = directory.appendingPathComponent("index.json")
        payloadsURL = directory.appendingPathComponent("items", isDirectory: true)
        do {
            // Clipboard contents are sensitive: only the current user may read them.
            for url in [directory, payloadsURL] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            }
        } catch {
            logger.error("Can't prepare the history folder: \(error.localizedDescription)")
        }
        load()
    }

    public func add(_ clip: Clip, at date: Date = Date()) {
        let existing = items.first { $0.fingerprint == clip.fingerprint }
        let item = HistoryItem(
            id: existing?.id ?? UUID(),
            kind: clip.kind,
            text: clip.text,
            fingerprint: clip.fingerprint,
            copiedAt: date,
            isPinned: existing?.isPinned ?? false,
            unpinnedAt: nil
        )
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(clip.payload).write(to: payloadURL(item.id), options: .atomic)
        } catch {
            logger.error("Can't save a copied item: \(error.localizedDescription)")
            return
        }
        update(items.filter { $0.id != item.id } + [item])
    }

    public func payload(for id: HistoryItem.ID) -> ClipPayload? {
        do {
            return try PropertyListDecoder().decode(ClipPayload.self, from: Data(contentsOf: payloadURL(id)))
        } catch {
            logger.error("Can't read a saved item: \(error.localizedDescription)")
            return nil
        }
    }

    /// For an item that was picked from the history.
    public func moveToTop(_ id: HistoryItem.ID, at date: Date = Date()) {
        var updated = items
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[index].copiedAt = date
        update(updated)
    }

    public func togglePin(_ id: HistoryItem.ID, at date: Date = Date()) {
        var updated = items
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[index].isPinned.toggle()
        updated[index].unpinnedAt = updated[index].isPinned ? nil : date
        update(updated)
    }

    public func remove(_ id: HistoryItem.ID) {
        update(items.filter { $0.id != id })
    }

    /// Removes everything except pinned items.
    public func clear() {
        update(items.filter(\.isPinned))
    }

    /// Unpinned items that were last copied, picked or unpinned before `cutoff`.
    public func expiredItems(before cutoff: Date) -> [HistoryItem] {
        items.filter { !$0.isPinned && max($0.copiedAt, $0.unpinnedAt ?? .distantPast) < cutoff }
    }

    public func removeExpired(before cutoff: Date) {
        let expired = Set(expiredItems(before: cutoff).map(\.id))
        if !expired.isEmpty { update(items.filter { !expired.contains($0.id) }) }
    }

    // MARK: - Storage

    private func payloadURL(_ id: UUID) -> URL {
        payloadsURL.appendingPathComponent("\(id.uuidString).plist")
    }

    /// Sorts, applies the limit, saves, then deletes payloads that are no longer listed.
    private func update(_ newItems: [HistoryItem]) {
        let sorted = newItems.sorted { $0.copiedAt > $1.copiedAt }
        let kept = sorted.filter(\.isPinned) + sorted.filter { !$0.isPinned }.prefix(limit)
        let removed = Set(items.map(\.id)).subtracting(kept.map(\.id))
        items = kept
        do {
            try JSONEncoder().encode(kept).write(to: indexURL, options: .atomic)
        } catch {
            logger.error("Can't save the history: \(error.localizedDescription)")
        }
        for id in removed {
            try? FileManager.default.removeItem(at: payloadURL(id))
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }
        do {
            items = try JSONDecoder().decode([HistoryItem].self, from: Data(contentsOf: indexURL))
        } catch {
            // Keep the unreadable file for recovery instead of overwriting it on the next copy.
            logger.error("Can't read the history, starting empty: \(error.localizedDescription)")
            let backup = indexURL.deletingLastPathComponent()
                .appendingPathComponent("index-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: indexURL, to: backup)
        }
    }
}
