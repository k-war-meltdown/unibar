#!/bin/bash
# Counts how often macOS showed either old bar, using macOS's own log.
# Usage: scripts/watch-bars.sh 5m     Exit code 0 means neither bar appeared.
set -uo pipefail
since="${1:-5m}"
if ! [[ "$since" =~ ^[0-9]+[mhd]$ ]]; then echo "usage: watch-bars.sh 5m   (a number followed by m, h or d)" >&2; exit 2; fi
count() { /usr/bin/log show --last "$since" --style compact --predicate "$1" 2>/dev/null | grep -c "$2"; }
top=$(count 'subsystem == "com.apple.menubar" AND eventMessage CONTAINS "MenuBar.revealed"' 'MenuBar.revealed')
dock=$(count 'process == "Dock" AND eventMessage CONTAINS "Showing all windows"' 'Showing all windows')
echo "top bar shown: $top"
echo "Dock shown: $dock"
[ "$top" -eq 0 ] && [ "$dock" -eq 0 ]
