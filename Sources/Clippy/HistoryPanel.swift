import AppKit
import ClippyCore
import SwiftUI
import os

private let trace = Logger(subsystem: "io.github.stefanmihalache.clippy", category: "trace")

/// The drop-down under the menu bar icon. It takes keyboard input without
/// activating Clippy, so the app you were typing in stays in front.
@MainActor
final class HistoryPanel: NSPanel {
    private static let size = NSSize(width: 360, height: 460)
    private static let cornerRadius: CGFloat = 20

    private let browser: HistoryBrowser
    private let onCopy: (HistoryItem) -> Void
    private var outsideClickMonitor: Any?
    private var iconFrame = NSRect.zero
    private var pendingClose: DispatchWorkItem?

    init(
        browser: HistoryBrowser,
        onCopy: @escaping (HistoryItem) -> Void,
        onShowMenu: @escaping () -> Void,
        onStartAtLogin: @escaping () -> Void
    ) {
        self.browser = browser
        self.onCopy = onCopy
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        title = "Clipboard History"
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true

        let host = NSHostingView(rootView: HistoryView(
            browser: browser,
            onCopy: onCopy,
            onShowMenu: onShowMenu,
            onStartAtLogin: onStartAtLogin
        ))
        contentView = Self.glass(around: host)
    }

    /// Liquid Glass where macOS has it, the classic translucent material before that.
    private static func glass(around content: NSView) -> NSView {
        #if compiler(>=6.2) // NSGlassEffectView needs the macOS 26 SDK.
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            // Regular glass turns almost opaque at this size. Clear glass lets the desktop
            // through, and the tint keeps the text readable on busy backgrounds.
            glass.style = .clear
            glass.tintColor = .panelTint
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }
        #endif
        let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = .roundedMask(radius: cornerRadius)
        content.frame = blur.bounds
        content.autoresizingMask = [.width, .height]
        blur.addSubview(content)
        return blur
    }

    override var canBecomeKey: Bool { true }

    func toggle(below button: NSStatusBarButton) {
        trace.notice("toggle visible=\(self.isVisible) event=\(NSApp.currentEvent?.type.rawValue ?? 0) at=\(NSApp.currentEvent?.timestamp ?? 0)")
        if isVisible {
            close()
        } else {
            show(below: button)
        }
    }

    func show(below button: NSStatusBarButton) {
        guard let buttonWindow = button.window else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        iconFrame = anchor.insetBy(dx: -2, dy: -2)
        var origin = NSPoint(x: anchor.midX - Self.size.width / 2, y: anchor.minY - Self.size.height - 4)
        if let screen = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - Self.size.width - 8)
        }
        setFrame(NSRect(origin: origin, size: Self.size), display: true)

        browser.reset()
        makeKeyAndOrderFront(nil)
        trace.notice("shown visible=\(self.isVisible) key=\(self.isKeyWindow)")
        // The first shadow is computed before the glass is drawn, which leaves dark corners.
        DispatchQueue.main.async { [weak self] in self?.invalidateShadow() }
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    trace.notice("outside click \(event.locationInWindow.x),\(event.locationInWindow.y) icon=\(self.iconFrame.debugDescription) at=\(event.timestamp)")
                    // The icon has its own action. Closing here too would make it open the panel again.
                    // For events outside this app, locationInWindow is a position on the screen.
                    if !self.iconFrame.contains(event.locationInWindow) { self.close() }
                }
            }
        }
    }

    override func close() {
        trace.notice("close visible=\(self.isVisible)")
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        pendingClose?.cancel()
        pendingClose = nil
        super.close()
    }

    override func resignKey() {
        super.resignKey()
        trace.notice("resignKey visible=\(self.isVisible) onIcon=\(self.iconFrame.contains(NSEvent.mouseLocation))")
        guard isVisible else { return }
        guard iconFrame.contains(NSEvent.mouseLocation) else { return close() }
        // Probably a click on the icon, whose action closes the panel in a moment. If not, the
        // mouse was only resting there, for example while switching apps with the keyboard.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.close() }
        }
        pendingClose?.cancel()
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey(event) { return }
        super.sendEvent(event)
    }

    /// ⌘ shortcuts arrive here, before the menu and the search field see them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleKey(event) || super.performKeyEquivalent(with: event)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        // Leave keys alone while an input method (Japanese, Chinese…) is composing.
        if let editor = firstResponder as? NSTextView, editor.hasMarkedText() { return false }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.specialKey
        if modifiers == .command {
            if key == .delete {
                guard let item = browser.selectedItem else { return false }
                browser.remove(item.id)
                return true
            }
            let characters = event.charactersIgnoringModifiers ?? ""
            if characters == "p", let item = browser.selectedItem {
                browser.store.togglePin(item.id)
                return true
            }
            if let number = Int(characters), (1...9).contains(number) {
                let visible = browser.visibleItems
                if number <= visible.count { onCopy(visible[number - 1]) }
                return true
            }
            return false
        }
        guard modifiers.isEmpty else { return false }

        switch key {
        case .upArrow?: browser.moveSelection(by: -1)
        case .downArrow?: browser.moveSelection(by: 1)
        case .carriageReturn?, .enter?:
            if let item = browser.selectedItem { onCopy(item) }
        default:
            guard event.keyCode == 53 else { return false } // Escape
            if browser.query.isEmpty { close() } else { browser.query = "" }
        }
        return true
    }
}

private extension NSColor {
    /// White text on dark glass needs a stronger tint when the desktop behind it is bright.
    /// On macOS 27 the glass darkens what's behind it by itself.
    static let panelTint = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if #available(macOS 27, *) {
            return isDark ? .clear : .white.withAlphaComponent(0.65)
        }
        return isDark ? .black.withAlphaComponent(0.55) : .white.withAlphaComponent(0.5)
    }
}

private extension NSImage {
    static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
