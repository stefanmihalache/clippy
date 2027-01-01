import CryptoKit
import XCTest
@testable import ClippyCore

@MainActor
final class HistoryTests: XCTestCase {
    private var directory: URL!
    private let key = SymmetricKey(size: .bits256)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore(_ texts: [String] = [], limit: Int = 200) -> HistoryStore {
        let store = HistoryStore(directory: directory, key: key, limit: limit)
        for (index, text) in texts.enumerated() {
            store.add(clip(text), at: Date(timeIntervalSince1970: Double(index)))
        }
        return store
    }

    private func clip(_ text: String) -> Clip {
        .text(text, representations: ["public.utf8-plain-text": Data(text.utf8)])
    }

    private func payloadFileCount() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("payloads").path).count
    }

    func testNewestFirstAndDuplicatesMoveToTop() {
        let store = makeStore(["a", "b", "a"])
        XCTAssertEqual(store.items.map(\.text), ["a", "b"])
    }

    func testLimitDropsOldestButKeepsPins() throws {
        let store = makeStore(["pinned"], limit: 2)
        store.togglePin(store.items[0].id)
        for text in ["a", "b", "c"] { store.add(clip(text)) }
        XCTAssertEqual(store.items.map(\.text), ["pinned", "c", "b"])
        XCTAssertEqual(try payloadFileCount(), 3)
    }

    func testCopyingAPinnedItemAgainKeepsItPinned() {
        let store = makeStore(["a", "b"])
        store.togglePin(store.items[1].id)
        store.add(clip("a"))
        XCTAssertEqual(store.items.map(\.isPinned), [true, false])
    }

    func testHistorySurvivesRelaunch() {
        let first = makeStore(["a", "b"])
        first.togglePin(first.items[1].id)
        let second = HistoryStore(directory: directory, key: key)
        XCTAssertEqual(second.items, first.items)
        XCTAssertEqual(second.payload(for: second.items[0].id), clip("a").payload)
    }

    func testClearKeepsPinsAndDeletesPayloads() throws {
        let store = makeStore(["a", "b", "c"])
        store.togglePin(store.items[0].id)
        store.clear()
        XCTAssertEqual(store.items.map(\.text), ["c"])
        XCTAssertEqual(try payloadFileCount(), 1)
    }

    func testUnreadableIndexIsSetAside() throws {
        _ = makeStore(["a"])
        try Data("nonsense".utf8).write(to: directory.appendingPathComponent("index.encrypted"))
        let store = HistoryStore(directory: directory, key: key)
        XCTAssertTrue(store.items.isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("index-unreadable-") })
    }

    func testHistoryFolderIsPrivate() throws {
        _ = makeStore()
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
    }

    func testSearchMatchesAllWordsIgnoringCaseAndAccents() {
        let browser = HistoryBrowser(store: makeStore(["Café menu", "menu", "other"]))
        browser.query = "MENU cafe"
        XCTAssertEqual(browser.visibleItems.map(\.text), ["Café menu"])
        XCTAssertEqual(browser.selectedItem?.text, "Café menu")
    }

    func testSelectionStartsAtNewestUnpinnedAndStopsAtEnds() {
        let store = makeStore(["a", "b", "c"])
        store.togglePin(store.items[2].id)
        let browser = HistoryBrowser(store: store)
        browser.reset()
        XCTAssertEqual(browser.selectedItem?.text, "c")
        browser.moveSelection(by: -5)
        XCTAssertEqual(browser.selectedItem?.text, "a")
        browser.moveSelection(by: 9)
        XCTAssertEqual(browser.selectedItem?.text, "b")
    }

    func testRemovingSelectsTheNextItem() {
        let browser = HistoryBrowser(store: makeStore(["a", "b", "c"]))
        browser.selectedID = browser.visibleItems[1].id
        browser.remove(browser.visibleItems[1].id)
        XCTAssertEqual(browser.selectedItem?.text, "a")
        browser.remove(browser.visibleItems[1].id)
        XCTAssertEqual(browser.selectedItem?.text, "c")
    }

    func testExpiredItemsAreRemovedButPinsStay() throws {
        let store = makeStore(["pinned", "old", "new"]) // Copied at 0, 1 and 2 seconds.
        store.togglePin(store.items[2].id)
        store.removeExpired(before: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(store.items.map(\.text), ["pinned", "new"])
        XCTAssertEqual(try payloadFileCount(), 2)
    }

    func testUnpinningOrPickingAnOldItemRestartsItsTime() {
        let store = makeStore(["unpinned", "picked", "old"])
        let unpinned = store.items[2].id
        store.togglePin(unpinned)
        store.togglePin(unpinned, at: Date(timeIntervalSince1970: 100))
        store.moveToTop(store.items[1].id, at: Date(timeIntervalSince1970: 100))
        store.removeExpired(before: Date(timeIntervalSince1970: 50))
        XCTAssertEqual(store.items.map(\.text), ["picked", "unpinned"])
    }

    func testAutoClearIsOffUntilChosen() {
        let suite = UUID().uuidString
        let userDefaults = UserDefaults(suiteName: suite)!
        defer { userDefaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(AutoClear.saved(in: userDefaults).cutoff())
        AutoClear.week.save(in: userDefaults)
        let now = Date(timeIntervalSince1970: 8 * 86_400)
        XCTAssertEqual(AutoClear.saved(in: userDefaults).cutoff(now: now), Date(timeIntervalSince1970: 86_400))
    }

    func testNothingReadableIsSaved() throws {
        _ = makeStore(["hunter2"])
        for case let url as URL in try XCTUnwrap(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)) {
            guard let data = try? Data(contentsOf: url) else { continue } // A folder.
            XCTAssertNil(data.range(of: Data("hunter2".utf8)), url.lastPathComponent)
        }
    }

    func testAnotherKeyCannotReadTheHistoryButKeepsIt() throws {
        _ = makeStore(["a"])
        let store = HistoryStore(directory: directory, key: SymmetricKey(size: .bits256))
        XCTAssertTrue(store.items.isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("index-unreadable-") })
    }

    func testUnencryptedHistoryIsTakenOverAndDeleted() throws {
        _ = makeStore(["new", "both"])
        let items = directory.appendingPathComponent("items")
        try FileManager.default.createDirectory(at: items, withIntermediateDirectories: true)
        // The format of 0.1.0, which has no unpinnedAt.
        let entries = try ["old", "both"].map { text -> String in
            let id = UUID().uuidString
            try PropertyListEncoder().encode(clip(text).payload).write(to: items.appendingPathComponent("\(id).plist"))
            return """
            {"id":"\(id)","kind":"text","text":"\(text)","fingerprint":"\(clip(text).fingerprint)","copiedAt":0,"isPinned":true}
            """
        }
        let oldIndex = directory.appendingPathComponent("index.json")
        try Data("[\(entries.joined(separator: ","))]".utf8).write(to: oldIndex)

        let store = HistoryStore(directory: directory, key: key)
        XCTAssertEqual(store.items.map(\.text), ["old", "both", "new"])
        XCTAssertEqual(store.payload(for: store.items[0].id), clip("old").payload)
        XCTAssertEqual(try payloadFileCount(), 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldIndex.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: items.path))
        XCTAssertEqual(HistoryStore(directory: directory, key: key).items, store.items)
    }

    func testKeyIsTheSameAtTheNextLaunch() throws {
        let first = try HistoryKey.load(in: directory)
        XCTAssertEqual(try HistoryKey.load(in: directory), first)
    }

    func testLostKeyIsAnErrorUntilTheHistoryIsSetAside() throws {
        _ = makeStore(["a"])
        XCTAssertThrowsError(try HistoryKey.load(in: directory))
        try HistoryKey.setAside(in: directory)
        XCTAssertNoThrow(try HistoryKey.load(in: directory))
    }
}
