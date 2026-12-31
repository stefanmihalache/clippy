import Foundation

/// How long unpinned items stay in the history. The raw value is a number of days, and what
/// gets saved. Never is 0, so nothing is deleted until the person picks a period.
public enum AutoClear: Int, CaseIterable, Sendable {
    case never = 0
    case day = 1
    case week = 7
    case month = 30

    private static let key = "autoClearDays"

    public static func saved(in userDefaults: UserDefaults = .standard) -> AutoClear {
        AutoClear(rawValue: userDefaults.integer(forKey: key)) ?? .never
    }

    public func save(in userDefaults: UserDefaults = .standard) {
        userDefaults.set(rawValue, forKey: Self.key)
    }

    /// Unpinned items from before this moment are due. Nil if nothing ever is.
    public func cutoff(now: Date = Date()) -> Date? {
        self == .never ? nil : now.addingTimeInterval(-Double(rawValue) * 24 * 60 * 60)
    }
}
