import Foundation

public enum NuiTimestamp {
    /// Normalizes server seconds, milliseconds, and nanoseconds to epoch milliseconds.
    public static func milliseconds(from value: Int64) -> Int64 {
        let magnitude = abs(value)
        if magnitude < 100_000_000_000 {
            return value * 1_000
        }
        if magnitude < 1_000_000_000_000_000 {
            return value
        }
        return value / 1_000_000
    }

    public static func date(from value: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(milliseconds(from: value)) / 1_000)
    }
}
