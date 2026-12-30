#!/bin/bash
# Live test: opens a small app that ignores "hide the menu bar", as some games do, and looks whether macOS's menu bar shows.
# UniBar has to run in the mode "Keep hidden". The test app takes the front for about six seconds. Do not touch the Mac meanwhile.
set -euo pipefail
"$(dirname "$0")/require-swift.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/BarTest.app/Contents"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.unibar.bartest</string><key>CFBundleName</key><string>BarTest</string>
<key>CFBundleExecutable</key><string>BarTest</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
P
cat > "$work/app.swift" <<'S'
import AppKit
final class Delegate: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 900, y: 400, width: 360, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "UniBar menu bar test"
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(0) }
    }
}
let delegate = Delegate(), menu = NSMenu()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
for name in ["BarTest", "File"] {
    let item = NSMenuItem()
    item.submenu = NSMenu(title: name)
    item.submenu?.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    menu.addItem(item)
}
NSApp.mainMenu = menu
NSApp.run()
S
cat > "$work/look.swift" <<'S'
import AppKit
func call<T>(_ name: String, _ type: T.Type) -> T { unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)!, to: type) }
let connection = call("CGSMainConnectionID", (@convention(c) () -> Int32).self)()
let find = call("SLSFindWindowAndOwner", (@convention(c) (Int32, Int32, Int32, Int32, UnsafeMutablePointer<CGPoint>, UnsafeMutablePointer<CGPoint>,
                                                          UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<Int32>) -> Int32).self)
func barID() -> UInt32? {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).first {
        $0[kCGWindowLayer as String] as? Int == 24 && $0[kCGWindowOwnerName as String] as? String == "Window Server"
    }?[kCGWindowNumber as String] as? UInt32
}
var out = 0, seen = 0, samples = 0
let end = Date.now.addingTimeInterval(7)
while Date.now < end {
    RunLoop.main.run(until: .now.addingTimeInterval(0.01))
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "app.unibar.bartest" else { continue }
    samples += 1
    guard let bar = barID() else { continue }
    out += 1
    // An invisible bar lets clicks through, so what a click would hit tells whether it can be seen.
    var point = CGPoint(x: CGDisplayBounds(CGMainDisplayID()).midX, y: 1), inside = CGPoint.zero, window: UInt32 = 0, owner: Int32 = 0
    _ = find(connection, 0, 1, 0, &point, &inside, &window, &owner)
    if window == bar { seen += 1 }
}
print("test app in front: \(samples) looks, macOS held the bar out: \(out), the bar could be seen: \(seen)")
if out < 20 { print("NOT TESTED: the test app did not stay in front."); exit(2) }
print(seen == 0 ? "PASSED" : "FAILED")
exit(seen == 0 ? 0 : 1)
S
swiftc -swift-version 6 "$work/app.swift" -o "$app/MacOS/BarTest"
swiftc -swift-version 6 "$work/look.swift" -o "$work/look"
open -n "$work/BarTest.app" --args -_HIHideMenuBar NO
# macOS gives an app that a script opens only half the front, so the test app is called once more, by way of Finder.
(sleep 1.2; open -b com.apple.finder; sleep 0.4; open "$work/BarTest.app") &
"$work/look"
