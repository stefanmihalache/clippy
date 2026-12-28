import Foundation

/// Apps whose copies are never recorded, by bundle identifier.
@MainActor
public final class IgnoredApps {
    /// Password managers, ignored until the person changes the list.
    static let defaults = [
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.dashlane.dashlanephonefinal",
        "com.lastpass.LastPass",
        "in.sinew.Enpass-Desktop",
        "me.proton.pass.electron",
        "org.keepassxc.keepassxc",
    ]

    private static let key = "ignoredApps"
    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public private(set) var bundleIDs: [String] {
        get { userDefaults.stringArray(forKey: Self.key) ?? Self.defaults }
        set { userDefaults.set(newValue, forKey: Self.key) }
    }

    public func contains(_ bundleID: String) -> Bool {
        bundleIDs.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    public func add(_ bundleID: String) {
        if !contains(bundleID) { bundleIDs.append(bundleID) }
    }

    public func remove(_ bundleID: String) {
        bundleIDs.removeAll { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }
}
