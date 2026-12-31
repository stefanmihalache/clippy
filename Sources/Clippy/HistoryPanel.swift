import AppKit
import ClippyCore
import SwiftUI

/// The history, under the menu bar icon or in the middle of the screen. It takes keyboard input without
/// activating Clippy, so the app you were typing in stays in front.
@MainActor
final class HistoryPanel: NSPanel {
    private static let size = NSSize(width: 360, height: 460)
    static let cornerRadius: CGFloat = 20

    private let browser: HistoryBrowser
    private let onCopy: (HistoryItem, _ asPlainText: Bool) -> Void
    private var outsideClickMonitor: Any?
    private var iconFrame = NSRect.zero

    init(
        browser: HistoryBrowser,
        onCopy: @escaping (HistoryItem, _ asPlainText: Bool) -> Void,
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

        // Together with clicks outside, this covers every way of moving on to something else.
        // Closing whenever the panel loses the keyboard would be simpler, but a notification
        // can take the keyboard for a moment too.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(movedOn), name: name, object: nil)
        }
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
        if isVisible {
            close()
        } else {
            show(below: button)
        }
    }

    func show(below button: NSStatusBarButton) {
        guard let buttonWindow = button.window else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        var origin = NSPoint(x: anchor.midX - Self.size.width / 2, y: anchor.minY - Self.size.height - 4)
        if let screen = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - Self.size.width - 8)
        }
        show(at: origin, icon: anchor)
    }

    /// For the keyboard shortcut. The icon can be hidden or on another screen, so this goes by
    /// the screen with the mouse instead.
    func toggleCentered(icon button: NSStatusBarButton) {
        if isVisible { return close() }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let origin = NSPoint(x: area.midX - Self.size.width / 2, y: area.midY - Self.size.height / 2)
        let icon = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
        show(at: origin, icon: icon)
    }

    private func show(at origin: NSPoint, icon: NSRect) {
        iconFrame = icon.insetBy(dx: -2, dy: -2)
        setFrame(NSRect(origin: origin, size: Self.size), display: true)

        browser.reset()
        makeKeyAndOrderFront(nil)
        // The first shadow is computed before the glass is drawn, which leaves dark corners.
        DispatchQueue.main.async { [weak self] in self?.invalidateShadow() }
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // The icon has its own action. Closing here too would make it open the panel again.
                    // For events outside this app, locationInWindow is a position on the screen.
                    if !self.iconFrame.contains(event.locationInWindow) { self.close() }
                }
            }
        }
    }

    @objc private func movedOn() {
        if isVisible { close() }
    }

    override func close() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        super.close()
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
        // ⌥ turns a copy into a plain text one.
        let asPlainText = modifiers.contains(.option)
        if modifiers == .command || modifiers == [.command, .option] {
            if let number = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(number) {
                let visible = browser.visibleItems
                if number <= visible.count { onCopy(visible[number - 1], asPlainText) }
                return true
            }
        }
        if modifiers == .command {
            if key == .delete {
                guard let item = browser.selectedItem else { return false }
                browser.remove(item.id)
                return true
            }
            if event.charactersIgnoringModifiers == "p", let item = browser.selectedItem {
                browser.store.togglePin(item.id)
                return true
            }
            return false
        }
        if modifiers.isEmpty || modifiers == .option, key == .carriageReturn || key == .enter {
            if let item = browser.selectedItem { onCopy(item, asPlainText) }
            return true
        }
        guard modifiers.isEmpty else { return false }

        switch key {
        case .upArrow?: browser.moveSelection(by: -1)
        case .downArrow?: browser.moveSelection(by: 1)
        default:
            guard event.keyCode == 53 else { return false } // Escape
            if browser.query.isEmpty { close() } else { browser.query = "" }
        }
        return true
    }
}

private extension NSColor {
    /// Slightly gray in light mode, so the panel doesn't vanish on a white window. White text
    /// on dark glass needs a stronger tint when the desktop behind it is bright.
    /// On macOS 27 the glass darkens what's behind it by itself.
    static let panelTint = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if #available(macOS 27, *) {
            return isDark ? .clear : NSColor(white: 0.92, alpha: 0.7)
        }
        return isDark ? .black.withAlphaComponent(0.7) : NSColor(white: 0.92, alpha: 0.7)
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
