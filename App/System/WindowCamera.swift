import CoreGraphics
import Foundation
import UniBarCore

/// Every picture UniBar takes of a window goes through here, one after the other and never many in a row. macOS takes a quick series
/// for a screen recording. It then adds a recording pill and, in a full top bar, pushes out other pills, also the app-control mark.
@MainActor enum WindowCamera {
    private static var budget = PictureBudget()

    /// An urgent picture is for something the user has just done. Nil when macOS has no picture, or after waiting for `patience` seconds.
    static func picture(of window: CGWindowID, sharp: Bool = false, urgent: Bool, patience: Int = 2) async -> CGImage? {
        for _ in 0..<(patience * 50) {
            if Task.isCancelled { return nil }
            if budget.take(at: ProcessInfo.processInfo.systemUptime, urgent: urgent) {
                return await Task.detached(priority: .userInitiated) { PrivateCalls.picture(of: window, sharp: sharp) }.value
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }
}
