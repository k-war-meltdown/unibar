#!/bin/bash
# Runs every automatic check. The last line must be: ALL CHECKS PASSED
# Without a signing certificate: scripts/check.sh CODE_SIGNING_ALLOWED=NO
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/require-swift.sh
echo "1/4 rules, words and menus"
scripts/rules.sh
scripts/interface.py | grep -v '^ok'
echo "2/4 core tests"
swift test --package-path Packages/UniBarCore 2>&1 | grep -E 'error:|recorded an issue|Test run with'
scripts/bluetooth-test.sh
scripts/pointer-test.sh
echo "3/4 build"
xcodegen generate --quiet
mkdir -p build
if ! xcodebuild -project UniBar.xcodeproj -scheme UniBar -configuration Debug -derivedDataPath build -quiet build "$@" \
    > build/last-build.log 2>&1; then
    grep -E '\.swift:[0-9]+:[0-9]+: error:|^error:|development team|[Ss]igning' build/last-build.log | sort -u | head -20
    echo "BUILD FAILED. The full log is build/last-build.log"
    exit 1
fi
echo "4/4 style"
swiftlint --quiet --strict
echo "ALL CHECKS PASSED"
