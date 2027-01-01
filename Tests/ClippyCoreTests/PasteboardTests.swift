import AppKit
import CryptoKit
import XCTest
@testable import ClippyCore

@MainActor
final class PasteboardTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var client: PasteboardClient { PasteboardClient(pasteboard) }

    override func setUp() async throws {
        pasteboard = NSPasteboard.withUniqueName()
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    private func put(_ contents: [NSPasteboard.PasteboardType: Data]) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        for (type, data) in contents { item.setData(data, forType: type) }
        pasteboard.writeObjects([item])
    }

    private func bitmap() -> NSBitmapImageRep {
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 30, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
    }

    /// Writing an item back and reading it again must give the same item,
    /// otherwise picking it from the history would create a duplicate.
    private func assertRoundTrips(_ clip: Clip, file: StaticString = #filePath, line: UInt = #line) {
        client.write(clip.payload)
        XCTAssertEqual(client.read(), clip, file: file, line: line)
    }

    func testTextKeepsFormatting() throws {
        put([.string: Data("hi".utf8), .html: Data("<b>hi</b>".utf8)])
        let clip = try XCTUnwrap(client.read())
        XCTAssertEqual(clip.kind, .text)
        XCTAssertEqual(clip.payload.representations["public.html"], Data("<b>hi</b>".utf8))
        assertRoundTrips(clip)
    }

    func testTIFFIsStoredAsPNG() throws {
        put([.tiff: try XCTUnwrap(bitmap().tiffRepresentation)])
        let clip = try XCTUnwrap(client.read())
        XCTAssertEqual(clip.text, "Image 30 × 20")
        XCTAssertEqual(Array(clip.payload.representations.keys), ["public.png"])
        assertRoundTrips(clip)
    }

    func testFiles() throws {
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: "/tmp/a b.txt"), URL(fileURLWithPath: "/tmp/c.txt")] as [NSURL])
        let clip = try XCTUnwrap(client.read())
        XCTAssertEqual(clip.kind, .files)
        XCTAssertEqual(clip.text, "a b.txt, c.txt")
        assertRoundTrips(clip)
    }

    func testPasswordsAndBlankTextAreIgnored() {
        put([.string: Data("hunter2".utf8), .init("org.nspasteboard.ConcealedType"): Data()])
        XCTAssertNil(client.read())
        put([.string: Data(" \n".utf8)])
        XCTAssertNil(client.read())
    }

    private func withMonitor(activeApp: String? = nil, _ body: (ClipboardMonitor, HistoryStore, IgnoredApps) throws -> Void) rethrows {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(directory: directory, key: SymmetricKey(size: .bits256))
        let suite = UUID().uuidString
        let userDefaults = UserDefaults(suiteName: suite)!
        defer { userDefaults.removePersistentDomain(forName: suite) }
        let ignoredApps = IgnoredApps(userDefaults: userDefaults)
        try body(ClipboardMonitor(client: client, store: store, ignoredApps: ignoredApps, activeApp: activeApp), store, ignoredApps)
    }

    func testIgnoredAppsAreSkippedEvenWhenSwitchingAppsQuickly() {
        withMonitor(activeApp: "com.apple.Passwords") { monitor, store, _ in
            put([.string: Data("hunter2".utf8)])
            monitor.activeAppDidChange(to: "com.apple.Safari")
            monitor.check()
            XCTAssertTrue(store.items.isEmpty)

            put([.string: Data("from Safari".utf8)])
            monitor.activeAppDidChange(to: "com.apple.Passwords")
            XCTAssertEqual(store.items.map(\.text), ["from Safari"])
        }
    }

    func testCopyCaughtHalfwayIsRecordedOnTheNextCheck() {
        withMonitor { monitor, store, _ in
            pasteboard.clearContents()
            monitor.check()
            pasteboard.declareTypes([.string], owner: nil)
            monitor.check()
            pasteboard.setString("late", forType: .string)
            monitor.check()
            XCTAssertEqual(store.items.map(\.text), ["late"])
        }
    }

    func testIgnoredAppsCanBeAddedAndRemoved() {
        withMonitor(activeApp: "com.example.Notes") { monitor, store, ignoredApps in
            ignoredApps.add("com.example.notes")
            put([.string: Data("one".utf8)])
            monitor.check()
            XCTAssertTrue(store.items.isEmpty)

            ignoredApps.remove("com.example.Notes")
            put([.string: Data("two".utf8)])
            monitor.check()
            XCTAssertEqual(store.items.map(\.text), ["two"])
            XCTAssertEqual(ignoredApps.bundleIDs, IgnoredApps.defaults)
        }
    }

    func testMonitorRecordsNewCopiesAndSkipsThoseMadeWhilePaused() {
        withMonitor { monitor, store, _ in
            put([.string: Data("one".utf8)])
            monitor.check()
            monitor.check()
            monitor.isPaused = true
            put([.string: Data("secret".utf8)])
            monitor.check()
            monitor.isPaused = false
            monitor.check()
            XCTAssertEqual(store.items.map(\.text), ["one"])
        }
    }

    func testPlainTextCopyKeepsTheSavedFormatting() throws {
        try withMonitor { monitor, store, _ in
            put([.string: Data("hi".utf8), .html: Data("<b>hi</b>".utf8)])
            monitor.check()
            put([.string: Data("newer".utf8)])
            monitor.check()

            let item = store.items[1]
            XCTAssertTrue(monitor.copy(item, asPlainText: true))
            XCTAssertEqual(pasteboard.string(forType: .string), "hi")
            XCTAssertNil(pasteboard.data(forType: .html))

            monitor.check()
            XCTAssertEqual(store.items.map(\.text), ["hi", "newer"])
            let saved = try XCTUnwrap(store.payload(for: item.id))
            XCTAssertEqual(saved.representations["public.html"], Data("<b>hi</b>".utf8))

            put([.string: Data("next".utf8)])
            monitor.check()
            XCTAssertEqual(store.items.first?.text, "next")
        }
    }

    func testPlainTextLeavesImagesAndFilesAlone() {
        let image = ClipPayload(representations: ["public.png": Data([1])])
        let files = ClipPayload(fileURLs: [URL(fileURLWithPath: "/tmp/a")])
        XCTAssertEqual(image.withoutFormatting, image)
        XCTAssertEqual(files.withoutFormatting, files)
    }
}
