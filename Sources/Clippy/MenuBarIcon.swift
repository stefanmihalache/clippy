import AppKit

extension NSImage {
    /// A white clipboard. The dark outline keeps it visible on a light menu bar.
    static let menuBarClipboard: NSImage = {
        let fill = symbol("clipboard.fill", color: .white)
        let outline = symbol("clipboard", color: .black.withAlphaComponent(0.6))
        let image = NSImage(size: fill.size, flipped: false) { rect in
            fill.draw(in: rect)
            outline.draw(in: rect)
            return true
        }
        image.accessibilityDescription = "Clippy"
        return image
    }()

    private static func symbol(_ name: String, color: NSColor) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            .applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) ?? NSImage()
    }
}
