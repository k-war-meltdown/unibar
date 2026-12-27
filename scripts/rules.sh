#!/bin/bash
# Finds code that breaks the hard rules.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
bad=0
# ban "reason" "pattern" "the one file that may use it"
ban() {
    local hits
    hits=$(grep -rnE "$2" App Shared Rescue Packages/UniBarCore/Sources --include='*.swift' | grep -v "^${3:-none}:")
    if [ -n "$hits" ]; then echo "RULE BROKEN: $1"; echo "$hits"; bad=1; fi
}
ban "undocumented macOS calls belong in PrivateCalls.swift" 'dlsym|@_silgen_name' App/System/PrivateCalls.swift
ban "never move the pointer" 'CGWarpMouseCursorPosition|CGDisplayMoveCursorToPoint'
ban "only MacSettings.swift may write macOS settings" 'CFPreferencesSet' Shared/MacSettings.swift
ban "only MacSettings.swift may restart the Dock" 'killall' Shared/MacSettings.swift
ban "use real glass, not a painted blur" 'NSVisualEffectView|Material\)|\.blur\('
ban "leave privacy marks alone" 'PrivacyIndicator'
exit $bad
