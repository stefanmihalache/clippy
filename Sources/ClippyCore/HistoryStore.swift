import Combine
import CryptoKit
import Foundation
import os

/// The clipboard history, saved encrypted to a private folder on this Mac.
///
/// The index lists the items and stays in memory. Each item's payload is its
/// own file in `payloads/`, so large images don't sit in RAM.
@MainActor
public final class HistoryStore: ObservableObject {
    /// Pinned items first, then newest first.
    @Published public private(set) var items: [HistoryItem] = []

    /// How many unpinned items to keep. Pinned items don't count.
    public let limit: Int

    private let directory: URL
    private let key: SymmetricKey
    private let indexURL: URL
    private let payloadsURL: URL
    private let logger = Logger(subsystem: "io.github.stefanmihalache.clippy", category: "history")

    nonisolated static func indexURL(in directory: URL) -> URL { directory.appendingPathComponent("index.encrypted") }
    nonisolated static func payloadsURL(in directory: URL) -> URL {
        directory.appendingPathComponent("payloads", isDirectory: true)
    }

    public init(directory: URL, key: SymmetricKey, limit: Int = 200) {
        self.limit = limit
        self.directory = directory
        self.key = key
        indexURL = Self.indexURL(in: directory)
        payloadsURL = Self.payloadsURL(in: directory)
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
        importUnencrypted()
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
            try write(encoder.encode(clip.payload), to: payloadURL(item.id))
        } catch {
            logger.error("Can't save a copied item: \(error.localizedDescription)")
            return
        }
        update(items.filter { $0.id != item.id } + [item])
    }

    public func payload(for id: HistoryItem.ID) -> ClipPayload? {
        do {
            return try PropertyListDecoder().decode(ClipPayload.self, from: read(payloadURL(id)))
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
        payloadsURL.appendingPathComponent("\(id.uuidString).encrypted")
    }

    private func write(_ data: Data, to url: URL) throws {
        // Combined is only nil for nonces of an unusual size.
        guard let sealed = try AES.GCM.seal(data, using: key).combined else { throw CocoaError(.fileWriteUnknown) }
        try sealed.write(to: url, options: .atomic)
    }

    private func read(_ url: URL) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: url)), using: key)
    }

    /// Sorts, applies the limit, saves, then deletes payloads that are no longer listed.
    /// Returns whether saving worked.
    @discardableResult
    private func update(_ newItems: [HistoryItem]) -> Bool {
        let sorted = newItems.sorted { $0.copiedAt > $1.copiedAt }
        let kept = sorted.filter(\.isPinned) + sorted.filter { !$0.isPinned }.prefix(limit)
        let removed = Set(items.map(\.id)).subtracting(kept.map(\.id))
        items = kept
        var isSaved = true
        do {
            try write(JSONEncoder().encode(kept), to: indexURL)
        } catch {
            isSaved = false
            logger.error("Can't save the history: \(error.localizedDescription)")
        }
        for id in removed {
            try? FileManager.default.removeItem(at: payloadURL(id))
        }
        return isSaved
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }
        do {
            items = try JSONDecoder().decode([HistoryItem].self, from: read(indexURL))
        } catch {
            logger.error("Can't read the history, starting empty: \(error.localizedDescription)")
            setAside(indexURL)
        }
    }

    /// Keeps an unreadable file for recovery instead of overwriting it on the next copy.
    private func setAside(_ url: URL) {
        let name = "index-unreadable-\(Int(Date().timeIntervalSince1970)).\(url.pathExtension)"
        try? FileManager.default.moveItem(at: url, to: directory.appendingPathComponent(name))
    }

    /// Takes over the history of Clippy 0.1.0, which wasn't encrypted, and deletes the original.
    /// Runs at every launch, because someone can go back to 0.1.0 for a while.
    private func importUnencrypted() {
        let oldIndex = directory.appendingPathComponent("index.json")
        let oldPayloads = directory.appendingPathComponent("items", isDirectory: true)
        guard FileManager.default.fileExists(atPath: oldIndex.path) else { return }
        let old: [HistoryItem]
        do {
            old = try JSONDecoder().decode([HistoryItem].self, from: Data(contentsOf: oldIndex))
        } catch {
            logger.error("Can't read the unencrypted history: \(error.localizedDescription)")
            return setAside(oldIndex)
        }
        let known = Set(items.map(\.fingerprint))
        var imported: [HistoryItem] = []
        for item in old where !known.contains(item.fingerprint) {
            let file = oldPayloads.appendingPathComponent("\(item.id.uuidString).plist")
            guard let payload = try? Data(contentsOf: file) else { continue }
            do {
                try write(payload, to: payloadURL(item.id))
            } catch {
                // Probably a full disk. The original is still there for the next launch.
                logger.error("Can't encrypt the old history: \(error.localizedDescription)")
                return
            }
            imported.append(item)
        }
        guard update(items + imported) else { return }
        try? FileManager.default.removeItem(at: oldPayloads)
        try? FileManager.default.removeItem(at: oldIndex)
    }
}
