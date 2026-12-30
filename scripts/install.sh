#!/bin/bash
# Builds UniBar and puts it in /Applications, so macOS keeps the permission you gave it.
#   scripts/install.sh           the fast version for daily use
#   scripts/install.sh --look    the same, with the gallery and the test report (--snapshot)
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/require-swift.sh
extra=()
folder=build
if [ "${1:-}" = "--look" ]; then extra=("SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG"); folder=build/look; fi
xcodegen generate --quiet
xcodebuild -project UniBar.xcodeproj -scheme UniBar -configuration Release -derivedDataPath "$folder" -quiet build ${extra[@]+"${extra[@]}"}
app="$folder/Build/Products/Release/UniBar.app"
codesign --verify --deep --strict "$app"
stage=$(mktemp -d /Applications/.unibar-install.XXXXXX)
ditto "$app" "$stage/UniBar.app"
codesign --verify --deep --strict "$stage/UniBar.app"
xcrun swift -swift-version 6 scripts/replace.swift "$stage/UniBar.app"
