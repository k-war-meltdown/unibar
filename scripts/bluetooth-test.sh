#!/bin/bash
# Calls the real Bluetooth callbacks from a background queue, as macOS does. Needs no app, no device and no permission.
# The test is added to the end of the real file, so it can reach the private class.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/require-swift.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat App/Controls/BluetoothStore.swift - > "$work/main.swift" <<'SWIFT'

enum ControlWork {
    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T { work() }
}

/// Stands in for a device and for a registration.
final class Fake: NSObject, @unchecked Sendable {
    @objc let addressString: String? = "not an address"
    @objc func unregister() {}
}

setvbuf(stdout, nil, _IONBF, 0)
@MainActor func check(_ name: String, _ selector: Selector, isWatching: Bool, expected: Int) {
    var calls = 0
    let watcher = BluetoothWatcher { dispatchPrecondition(condition: .onQueue(.main)); calls += 1 }
    if isWatching { watcher.pretendToWatch(Fake()) }
    print("\(name):", terminator: " ")
    DispatchQueue(label: "like.iobluetooth").async { _ = watcher.perform(selector, with: Fake(), with: Fake()) }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    print(calls == expected ? "ok" : "FAILED, \(calls) updates instead of \(expected)")
    if calls != expected { exit(1) }
}
extension BluetoothWatcher {
    func pretendToWatch(_ fake: Fake) { notes["all"] = unsafeBitCast(fake, to: IOBluetoothUserNotification.self) }
    static let came = #selector(connected(_:device:)), left = #selector(disconnected(_:device:))
}
let only = CommandLine.arguments.dropFirst().first
if only != "left" {
    check("device connects on a background queue", BluetoothWatcher.came, isWatching: true, expected: 1)
}
check("device disconnects on a background queue", BluetoothWatcher.left, isWatching: true, expected: 1)
check("device connects after UniBar stopped watching", BluetoothWatcher.came, isWatching: false, expected: 0)
SWIFT
swiftc -swift-version 6 -target arm64-apple-macosx27.0 "$work/main.swift" -o "$work/test"
"$work/test" "$@"
