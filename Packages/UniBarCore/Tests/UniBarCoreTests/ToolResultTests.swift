import Foundation
import Testing
import UniBarCore

struct ToolResultTests {
    @Test func drainsBothStreamsBeforeExit() {
        let result = ToolResult.run("/bin/sh", ["-c", "/usr/bin/head -c 1048576 /dev/zero >&2; printf done"], timeout: .seconds(5))
        #expect(result.isOK)
        #expect(result.output == "done")
        #expect(result.error.utf8.count == 1_048_576)
    }

    @Test func drainsBeyondBothLimits() {
        let result = ToolResult.run("/bin/sh", ["-c", "/usr/bin/head -c 2097152 /dev/zero >&2; /usr/bin/head -c 2097152 /dev/zero"],
                                    timeout: .seconds(5), outputLimit: 123, errorLimit: 456)
        #expect(result.isOK)
        #expect(result.output.utf8.count == 123 && result.outputTruncated)
        #expect(result.error.utf8.count == 456 && result.errorTruncated)
    }

    @Test func largeListIsCompleteAtExactLimit() {
        let result = ToolResult.run("/usr/bin/head", ["-c", "2097152", "/dev/zero"], outputLimit: 2_097_152)
        #expect(result.isOK && !result.outputTruncated)
        #expect(result.output.utf8.count == 2_097_152)
    }

    @Test func timeoutStopsContinuousOutputEvenWhenTerminationIsIgnored() {
        let start = ContinuousClock.now
        let result = ToolResult.run("/bin/sh", ["-c", "trap '' TERM; while :; do printf x; done"], timeout: .milliseconds(150), outputLimit: 0)
        #expect(!result.isOK && result.error.contains("timed out"))
        #expect(start.duration(to: .now) < .seconds(3))
    }

    @Test func timeoutAlsoWorksAfterPipesClose() {
        let start = ContinuousClock.now
        let result = ToolResult.run("/bin/sh", ["-c", "exec 1>&- 2>&-; exec /bin/sleep 10"], timeout: .milliseconds(200))
        #expect(!result.isOK)
        #expect(result.error.contains("timed out"))
        #expect(start.duration(to: .now) < .seconds(3))
    }

    @Test func preservesFailureDetails() {
        let result = ToolResult.run("/bin/sh", ["-c", "printf problem >&2; exit 7"])
        #expect(!result.isOK)
        #expect(result.error == "problem")
        #expect(!ToolResult.run("/no/such/tool", []).isOK)
    }
}
