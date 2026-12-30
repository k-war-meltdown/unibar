#!/bin/bash
set -euo pipefail
for tool in 'xcrun swiftc' 'swiftc' 'swift'; do
    version=$($tool --version 2>&1)
    if ! grep -Eq '(^| )Swift version 6\.4\.4( |$)' <<<"$version"; then
        echo "UniBar requires Swift 6.4.4. $tool reported $version" >&2
        exit 1
    fi
done
