import AppKit
import Darwin

// Keep the previous bundle until the same process has survived 12 seconds after launch.
let disk = FileManager.default
let target = URL(filePath: "/Applications/UniBar.app", directoryHint: .isDirectory)
let identifier = "app.unibar.UniBar"
let executable = "Contents/MacOS/UniBar"

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else { fail("Pass a signed UniBar app to install.") }
let staged = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory).standardizedFileURL
guard staged != target, staged.deletingLastPathComponent().deletingLastPathComponent().path == "/Applications",
      staged.deletingLastPathComponent().lastPathComponent.hasPrefix(".unibar-install."),
      Bundle(url: staged)?.bundleIdentifier == identifier,
      disk.isExecutableFile(atPath: staged.appending(path: executable).path) else { fail("Invalid staging path or app.") }

func running() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { !$0.isTerminated }
}

struct Identity: Equatable {
    let volume: dev_t
    let inode: ino_t
    let birth: Int
    let nanos: Int

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        volume = info.st_dev
        inode = info.st_ino
        birth = info.st_birthtimespec.tv_sec
        nanos = info.st_birthtimespec.tv_nsec
    }
}

let parent = staged.deletingLastPathComponent()
guard let stagingFolder = Identity(parent), let incoming = Identity(staged) else { fail("The staging directory changed.") }
let original = Identity(target)
let replacing = disk.fileExists(atPath: target.path)
if replacing {
    guard original != nil, Bundle(url: target)?.bundleIdentifier == identifier else {
        fail("The destination is not a regular UniBar app bundle.")
    }
}
let previous = running()
guard previous.allSatisfy({ $0.bundleURL?.standardizedFileURL.path == target.path }) else {
    fail("A different copy of UniBar is running. Nothing was replaced.")
}
for app in previous where !app.terminate() { fail("Could not request a normal quit.") }
let deadline = ContinuousClock.now + .seconds(20)
while !running().isEmpty && ContinuousClock.now < deadline {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
}
guard running().isEmpty else { fail("UniBar is still running. The installed app was left in place.") }

func launch() -> Bool {
    let task = Process()
    task.executableURL = URL(filePath: "/usr/bin/open")
    task.arguments = ["-n", target.path]
    do { try task.run() } catch { return false }
    let limit = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < limit {
        if let app = running().first(where: { $0.bundleURL?.path == target.path && $0.isFinishedLaunching }) {
            let stableAt = ContinuousClock.now + .seconds(12)
            repeat {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
                guard !app.isTerminated, running().contains(app) else { return false }
            } while ContinuousClock.now < stableAt
            return true
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    return false
}

guard Identity(parent) == stagingFolder, Identity(staged) == incoming, Identity(target) == original else {
    fail("An app changed while waiting for quit. Nothing was replaced.")
}
guard renamex_np(staged.path, target.path, UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
    let reason = String(cString: strerror(errno))
    if !previous.isEmpty { _ = launch() }
    fail("Could not install UniBar. " + reason)
}
func swapMatches() -> Bool {
    Identity(parent) == stagingFolder && Identity(target) == incoming && Identity(staged) == original
}
guard swapMatches() else { fail("Concurrent installation detected. Kept both bundles. Check " + parent.path) }
guard launch() else {
    if replacing, running().isEmpty, swapMatches(), renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 {
        let restarted = launch()
        fail("The replacement failed its launch check. Restored the previous app. "
             + (restarted ? "It is running." : "Could not verify its restart."))
    }
    fail("Launch could not be verified. Retained the staging directory at " + staged.deletingLastPathComponent().path)
}
guard swapMatches() else { fail("The installed or previous bundle changed. Kept the staging directory at " + parent.path) }
if replacing { try disk.removeItem(at: staged) }
if Identity(parent) == stagingFolder { _ = rmdir(parent.path) }
print("UniBar is installed and running.")
