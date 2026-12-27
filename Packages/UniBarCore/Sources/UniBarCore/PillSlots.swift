/// How often UniBar may take a picture of a window. macOS takes many pictures in a row for a screen recording.
public struct PictureBudget: Sendable {
    private var times: [Double] = []
    public init() {}

    /// At most three pictures in 1.2 seconds, for example after a click, and eleven in ten seconds. Routine ones come every
    /// 1.1 seconds at most and leave room for urgent ones.
    public mutating func take(at now: Double, urgent: Bool) -> Bool {
        times.removeAll { now - $0 >= 10 }
        guard times.filter({ now - $0 < 1.2 }).count < 3, times.count < (urgent ? 11 : 8),
              urgent || times.last.map({ now - $0 >= 1.1 }) ?? true else { return false }
        times.append(now)
        return true
    }
}

/// Which pills stand in the bar, and in which order. Each has one place that never changes while others come and go.
public struct PillSlots: Sendable {
    private var missing: [String: Int] = [:]
    public init() {}

    /// `seen` are the owners of the pills in macOS's bar now. During a recording macOS pushes pills out of a full bar although they
    /// are still there for the user, so nothing goes away then. Otherwise a pill has to be missing three times in a row.
    public mutating func update(_ seen: [String], isRecording: Bool) -> [String] {
        for owner in Set(seen) { missing[owner] = 0 }
        if !isRecording { for owner in missing.keys where !seen.contains(owner) { missing[owner, default: 0] += 1 } }
        missing = missing.filter { $0.value < 3 }
        func place(_ owner: String) -> Int { owner == LivePill.appControl ? 0 : owner == LivePill.media ? 1 : 2 }
        return missing.keys.sorted { (place($0), $0) < (place($1), $1) }
    }
}
