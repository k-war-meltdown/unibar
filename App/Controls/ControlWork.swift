import AppKit
import ApplicationServices

/// The answer of a command line tool.
struct ToolResult: Sendable {
    var isOK: Bool
    var output: String
    var error: String
}

/// Runs slow work away from the main thread, so the bar never waits.
enum ControlWork {
    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async { answer.resume(returning: work()) }
        }
    }

    static func tool(_ path: String, _ arguments: [String]) async -> ToolResult {
        await run {
            let process = Process(), out = Pipe(), problems = Pipe()
            process.executableURL = URL(filePath: path)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = out
            process.standardError = problems
            do { try process.run() } catch { return ToolResult(isOK: false, output: "", error: error.localizedDescription) }
            let output = out.fileHandleForReading.readDataToEndOfFile()
            let error = problems.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return ToolResult(isOK: process.terminationStatus == 0, output: String(decoding: output, as: UTF8.self),
                              error: String(decoding: error, as: UTF8.self))
        }
    }

    /// Runs outside UniBar's own process, because macOS holds the caller while it asks the user for permission.
    static func script(_ text: String) async -> ToolResult { await tool("/usr/bin/osascript", ["-e", text]) }

    /// True when the user already lets UniBar control this app. Never asks. The app has to be running.
    static func mayControl(_ bundleID: String) async -> Bool {
        await run {
            let every: UInt32 = 0x2A2A_2A2A       // "****": any command
            let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
            return withExtendedLifetime(target) {
                guard let place = target.aeDesc else { return false }
                return AEDeterminePermissionToAutomateTarget(place, every, every, false) == noErr
            }
        }
    }
}

/// Listens to one notice that apps send to each other, also while UniBar is in the background.
@MainActor final class DistributedWatch: NSObject {
    private let handler: @MainActor ([String: String]) -> Void

    init(_ name: String, handler: @escaping @MainActor ([String: String]) -> Void) {
        self.handler = handler
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(received(_:)), name: Notification.Name(name),
                                                            object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func received(_ note: Notification) {
        var values: [String: String] = [:]
        for (key, value) in note.userInfo ?? [:] {
            if let key = key as? String, let value = value as? String { values[key] = value }
        }
        handler(values)
    }

    func stop() { DistributedNotificationCenter.default().removeObserver(self) }
}

/// Opens the controls that macOS keeps for itself. When one does not open, the real top bar is the way there.
@MainActor enum NativeControls {
    static func open(_ names: [String], _ app: AppState) {
        PopoverCenter.shared.close()
        Task { if await !pressAny(names) { app.showMenuBar() } }
    }

    static func controlCenter(_ app: AppState) { open(["controlcenter", "Control Center"], app) }
    static func notificationCenter(_ app: AppState) {
        NoticeMover.shared.willOpenCenter()
        open(["clock"], app)
    }
    static func screenMirroring(_ app: AppState) {
        open(["screenmirroring", "screen-mirroring", "Screen Mirroring", "controlcenter", "Control Center"], app)
    }
    static func spotlight(_ app: AppState) { open(["spotlight"], app) }
    static func switchUser(_ app: AppState) { open(["userswitcher", "user-switcher", "Fast User", "controlcenter", "Control Center"], app) }

    static func siri(_ app: AppState) {
        PopoverCenter.shared.close()
        Task {
            if await pressAny(["siri"]) { return }
            if !NSWorkspace.shared.open(URL(filePath: "/System/Applications/Siri.app")) { app.showMenuBar() }
        }
    }

    static func airDrop(_ app: AppState) {
        PopoverCenter.shared.close()
        let window = URL(filePath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
        if !NSWorkspace.shared.open(window) { controlCenter(app) }
    }

    /// Runs Lock Screen in the Apple menu. It is found by its shortcut, Control-Command-Q, so it works in every language.
    static func lockScreen(_ app: AppState) {
        PopoverCenter.shared.close()
        let menu = app.menus.titles.first?.submenu
        Task {
            var lines: [AXMenuLine] = []
            if let menu { lines = await AXClient.shared.lines(ofMenu: menu) }
            if let line = lines.first(where: { $0.character?.uppercased() == "Q" && $0.modifiers == 4 }),
               await AXClient.shared.press(line.node) { return }
            app.showMenuBar()
        }
    }

    private static func pressAny(_ names: [String]) async -> Bool {
        for name in names { if await NativeItem.press(name) { return true } }
        return false
    }
}
