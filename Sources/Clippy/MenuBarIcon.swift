import AppKit

extension NSImage {
    /// A solid clipboard. As a template, macOS draws it white on a dark menu bar and black on
    /// a light one, like the icons next to it.
    static let menuBarClipboard: NSImage = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let image = NSImage(systemSymbolName: "clipboard.fill", accessibilityDescription: "Clippy")?
            .withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        return image
    }()
}
