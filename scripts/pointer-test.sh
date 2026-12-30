#!/bin/bash
# Exercise the real event callback off the main actor without posting events or requesting permission.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/require-swift.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed '/^import UniBarCore$/d' App/System/PointerGuardTap.swift > "$work/main.swift"
cat >> "$work/main.swift" <<'SWIFT'

extension PointerGuardTap {
    static func exerciseCallback() {
        precondition(!Thread.isMainThread)
        let tap = PointerGuardTap(rules: PointerGuard(displays: []), cornerReached: { _ in },
                                  topBarAsked: { _ in }, stopped: { _ in })
        guard let event = CGEvent(source: nil) else { fatalError("Cannot create local event") }
        withExtendedLifetime(tap) {
            let info = Unmanaged.passUnretained(tap).toOpaque()
            // The callback ignores the proxy. Use a valid address as an opaque token.
            let result = eventCallback(OpaquePointer(info), .mouseMoved, event, info)
            precondition(result?.takeUnretainedValue() === event)
        }
    }
}

let done = DispatchSemaphore(value: 0)
Thread.detachNewThread {
    PointerGuardTap.exerciseCallback()
    done.signal()
}
precondition(done.wait(timeout: .now() + 5) == .success)
print("Pointer callback on a worker thread passed")
SWIFT
swiftc -swift-version 6 -O "$work/main.swift" Packages/UniBarCore/Sources/UniBarCore/PointerGuard.swift -o "$work/test"
"$work/test"
