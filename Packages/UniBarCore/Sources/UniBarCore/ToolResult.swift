import Foundation

/// Runs on a worker queue. Poll both pipes together so a full error pipe cannot block stdout.
public struct ToolResult: Sendable {
    public let isOK: Bool
    public let output: String
    public let error: String

    public let outputTruncated: Bool
    public let errorTruncated: Bool

    private init(isOK: Bool, output: String, error: String, outputTruncated: Bool = false, errorTruncated: Bool = false) {
        self.isOK = isOK
        self.output = output
        self.error = error
        self.outputTruncated = outputTruncated
        self.errorTruncated = errorTruncated
    }

    /// The limits apply independently. Keep draining discarded bytes so verbose commands can still finish.
    public static func run(_ path: String, _ arguments: [String], timeout: Duration = .seconds(120),
                           outputLimit: Int = 1_048_576, errorLimit: Int = 1_048_576) -> Self {
        guard timeout > .zero else { return Self(isOK: false, output: "", error: "Command timed out.") }
        let limits = [max(0, outputLimit), max(0, errorLimit)]
        var truncated = [false, false]
        let process = Process(), pipes = [Pipe(), Pipe()]
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipes[0]
        process.standardError = pipes[1]
        var streams = pipes.map { pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        defer { for pipe in pipes { try? pipe.fileHandleForReading.close() } }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return Self(isOK: false, output: "", error: error.localizedDescription) }
        let deadline = ContinuousClock.now + timeout
        var data = [Data(), Data()], buffer = [UInt8](repeating: 0, count: 32_768)
        var failure: String?
        while streams.contains(where: { $0.fd >= 0 }) || process.isRunning {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { failure = "Command timed out."; break }
            let milliseconds = max(1, Int(min(remaining, .milliseconds(100)).components.attoseconds / 1_000_000_000_000_000))
            if streams.allSatisfy({ $0.fd < 0 }) {
                _ = finished.wait(timeout: .now() + .milliseconds(milliseconds))
                continue
            }
            let ready = poll(&streams, 2, Int32(milliseconds))
            if ready < 0 && errno != EINTR { failure = "Could not read command output."; break }
            if ready <= 0 { continue }
            for index in streams.indices where streams[index].revents != 0 {
                let count = read(streams[index].fd, &buffer, buffer.count)
                if count > 0 {
                    let keep = min(count, limits[index] - data[index].count)
                    if keep > 0 { data[index].append(contentsOf: buffer.prefix(keep)) }
                    if keep < count { truncated[index] = true }
                } else if count == 0 {
                    streams[index].fd = -1
                } else if errno != EINTR {
                    failure = "Could not read command output."
                    break
                }
            }
            if failure != nil { break }
        }
        if let failure {
            stop(process, finished: finished)
            return Self(isOK: false, output: "", error: failure)
        }
        return Self(isOK: process.terminationStatus == 0, output: String(decoding: data[0], as: UTF8.self),
                    error: String(decoding: data[1], as: UTF8.self), outputTruncated: truncated[0], errorTruncated: truncated[1])
    }

    private static func stop(_ process: Process, finished: DispatchSemaphore) {
        guard process.isRunning else { return }
        process.terminate()
        if finished.wait(timeout: .now() + .milliseconds(250)) == .timedOut, process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            _ = finished.wait(timeout: .now() + .milliseconds(250))
        }
    }
}
