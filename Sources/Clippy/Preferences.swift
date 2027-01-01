import Foundation

/// Switches in the options menu that the history panel shows too.
enum Preferences {
    static let plainTextKey = "plainText"
    static let autoPasteKey = "autoPaste"
    /// Whether the history panel can stop offering it.
    static let answeredAutoPasteKey = "answeredAutoPaste"

    /// Whether picking an item drops its formatting. Holding ⌥ does the opposite.
    static var plainText: Bool {
        get { UserDefaults.standard.object(forKey: plainTextKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: plainTextKey) }
    }

    static var autoPaste: Bool {
        get { UserDefaults.standard.bool(forKey: autoPasteKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoPasteKey) }
    }
}
