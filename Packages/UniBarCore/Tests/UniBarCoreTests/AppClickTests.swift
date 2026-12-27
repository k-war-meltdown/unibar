import Testing
@testable import UniBarCore

struct AppClickTests {
    @Test func clickingAnApp() {
        #expect(AppClick.action(isRunning: false, isFront: false, openWindows: 0, minimizedWindows: 0) == .launch)
        #expect(AppClick.action(isRunning: true, isFront: true, openWindows: 0, minimizedWindows: 0) == .reopen)
        #expect(AppClick.action(isRunning: true, isFront: false, openWindows: 2, minimizedWindows: 0) == .activate)
        #expect(AppClick.action(isRunning: true, isFront: true, openWindows: 0, minimizedWindows: 1) == .activate)
        #expect(AppClick.action(isRunning: true, isFront: true, openWindows: 2, minimizedWindows: 0) == .showWindows)
        #expect(AppClick.action(isRunning: true, isFront: true, openWindows: 1, minimizedWindows: 0) == .minimize)
    }
}
