import Testing
import UniBarCore

struct WindowPollingTests {
    @Test func missingWindowBacksOffAcrossEventBursts() {
        var policy = NoticePolling()
        var now = ContinuousClock.now
        for delay in [16, 32, 64, 100, 250, 250, 250] {
            let retry = policy.missed(at: now)
            #expect(retry == (delay < 250))
            now += .milliseconds(delay)
            #expect(policy.nextCheck == now)
        }
        now += .seconds(2)
        #expect(policy.missed(at: now) == true)
        #expect(policy.nextCheck == now + .milliseconds(16))
    }

    @Test func activeWindowHasMinimumGapAndBoundedRediscovery() {
        var policy = NoticePolling()
        let start = ContinuousClock.now
        #expect(policy.shouldDiscover(tracking: false, requested: false, now: start) == true)
        for tick in 1..<125 {
            #expect(policy.shouldDiscover(tracking: true, requested: true, now: start + .milliseconds(tick)) == false)
        }
        #expect(policy.shouldDiscover(tracking: true, requested: true, now: start + .milliseconds(125)) == true)
        #expect(policy.shouldDiscover(tracking: true, requested: false, now: start + .milliseconds(624)) == false)
        #expect(policy.shouldDiscover(tracking: true, requested: false, now: start + .milliseconds(625)) == true)
        policy.found(at: start, quiet: .zero)
        #expect(policy.nextCheck == start + .milliseconds(16))
        policy.found(at: start, quiet: .seconds(5))
        #expect(policy.nextCheck == start + .milliseconds(50))
    }

    @Test func panelDiscoveryHasFastFirstCheckAndBoundedRetries() {
        #expect(PanelPolling.delays.count <= 8)
        #expect(PanelPolling.delays.first == .milliseconds(6))
        #expect(PanelPolling.delays.reduce(.zero, +) >= .milliseconds(400))
        #expect(PanelPolling.delays.reduce(.zero, +) < .milliseconds(500))
    }
}
