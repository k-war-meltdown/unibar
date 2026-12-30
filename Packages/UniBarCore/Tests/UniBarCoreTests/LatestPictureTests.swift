import Testing
import UniBarCore

struct LatestPictureTests {
    @Test func aBusyDisplayDrawsOnlyTheNewestPicture() {
        let feed = LatestPicture<Int>()
        #expect(feed.offer(0))
        for i in 1...1000 { #expect(!feed.offer(i)) }
        #expect(feed.take() == 1000)
        #expect(feed.take() == nil)
        #expect(feed.offer(1001))
        #expect(feed.take() == 1001)
    }

    @Test func stoppingDropsPendingAndLatePictures() {
        let feed = LatestPicture<Int>()
        #expect(feed.offer(1))
        feed.stop()
        #expect(!feed.offer(2))
        #expect(feed.take() == nil)
    }
}
