/// Turns two readings of a counter into something to show.
public enum LoadMath {
    public static func percent(busy: (old: UInt64, new: UInt64), total: (old: UInt64, new: UInt64)) -> Double {
        guard total.new > total.old, busy.new >= busy.old else { return 0 }
        return min(100, Double(busy.new - busy.old) / Double(total.new - total.old) * 100)
    }
    /// Bytes per second. Zero when the counter started again or no time has passed.
    public static func rate(old: UInt64, new: UInt64, seconds: Double) -> Double {
        guard new >= old, seconds > 0 else { return 0 }
        return Double(new - old) / seconds
    }
}
