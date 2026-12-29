#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
xcrun swiftc ios/FlightLog/Core/*.swift mac/MapFraming.swift mac/Routes.swift mac/Tests/RoutesTest.swift -o "$tmp/check"
"$tmp/check" "$@"
