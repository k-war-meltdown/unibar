/// Where something stands: always in the bar, behind the three dots, or nowhere.
public enum BarPlace: String, Codable, CaseIterable, Sendable { case show, fold, hide }

/// Turns the user's choices into what the bar shows.
public enum WhatShows {
    public static func isInBar(_ choice: BarPlace, unfolded: Bool) -> Bool { choice == .show || choice == .fold && unfolded }

    /// How many small icons each step shows when space gets short: the user's number, down to five, then none.
    public static func trayCounts(total: Int, most: Int) -> [Int] {
        let first = min(total, max(0, most))
        return first == 0 ? [0] : Array(stride(from: first, through: min(5, first), by: -1)) + [0]
    }
}
