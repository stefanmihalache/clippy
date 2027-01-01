import Carbon.HIToolbox
import Foundation

/// The key combinations to choose from for opening the history. The raw value gets saved.
enum ShortcutChoice: String, CaseIterable {
    case controlCommandV, shiftCommandV, shiftCommandC, off

    var title: String {
        switch self {
        case .controlCommandV: "⌃⌘V"
        case .shiftCommandV: "⇧⌘V"
        case .shiftCommandC: "⇧⌘C"
        case .off: "Off"
        }
    }

    fileprivate var keys: (code: Int, modifiers: Int)? {
        switch self {
        case .controlCommandV: (kVK_ANSI_V, controlKey | cmdKey)
        case .shiftCommandV: (kVK_ANSI_V, shiftKey | cmdKey)
        case .shiftCommandC: (kVK_ANSI_C, shiftKey | cmdKey)
        case .off: nil
        }
    }
}

/// A shortcut that works in every app. Carbon is old, but its hot keys are the only kind
/// that need no Accessibility or Input Monitoring permission.
@MainActor
final class GlobalShortcut {
    private static let key = "shortcut"

    private let onPress: () -> Void
    private var hotKey: EventHotKeyRef?
    private var isHandlerInstalled = false

    init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    private(set) var choice: ShortcutChoice {
        get { UserDefaults.standard.string(forKey: Self.key).flatMap { ShortcutChoice(rawValue: $0) } ?? .controlCommandV }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.key) }
    }

    /// Turns on the saved choice.
    func start() {
        register(choice)
    }

    /// Returns false, and keeps the old shortcut, if macOS refuses the new one.
    func change(to newChoice: ShortcutChoice) -> Bool {
        guard register(newChoice) else {
            register(choice)
            return false
        }
        choice = newChoice
        return true
    }

    @discardableResult
    private func register(_ choice: ShortcutChoice) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let keys = choice.keys else { return true }
        guard installHandler() else { return false }
        let id = EventHotKeyID(signature: 0x434C_5059, id: 1) // "CLPY"
        return RegisterEventHotKey(
            UInt32(keys.code), UInt32(keys.modifiers), id, GetApplicationEventTarget(), 0, &hotKey
        ) == noErr
    }

    /// The handler points at this object without keeping it alive. The app delegate does that.
    private func installHandler() -> Bool {
        if isHandlerInstalled { return true }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.onPress() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
        isHandlerInstalled = status == noErr
        return isHandlerInstalled
    }
}
