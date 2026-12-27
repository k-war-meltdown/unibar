#!/bin/bash
# Builds UniBar and puts it in /Applications, so macOS keeps the permission you gave it.
#   scripts/install.sh           the fast version for daily use
#   scripts/install.sh --look    the same, with the gallery and the test report (--snapshot)
set -euo pipefail
cd "$(dirname "$0")/.."
extra=()
folder=build
if [ "${1:-}" = "--look" ]; then extra=("SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG"); folder=build/look; fi
xcodegen generate --quiet
xcodebuild -project UniBar.xcodeproj -scheme UniBar -configuration Release -derivedDataPath "$folder" -quiet build ${extra[@]+"${extra[@]}"}
osascript -e 'tell application id "app.unibar.UniBar" to quit' 2>/dev/null || true
sleep 1
rm -rf /Applications/UniBar.app
ditto "$folder/Build/Products/Release/UniBar.app" /Applications/UniBar.app
pgrep -x UniBar >/dev/null || open -n /Applications/UniBar.app
echo "UniBar is installed and running."
