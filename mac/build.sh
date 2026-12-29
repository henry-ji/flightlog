#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/FlightLog Native.app"
res="$app/Contents/Resources"
src=ios/FlightLog
mkdir -p "$res" "$app/Contents/MacOS"
cp -R "$src"/{Catalog.json,Globe.metal.txt,LandMask.png,en.lproj,zh-Hans.lproj} "$res/"
cp -R vendor/airlines "$res/"
cp mac/Info.plist "$app/Contents/"
version=$(node -p "require('./package.json').version")
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
icons=$(mktemp -d)/FlightLog.iconset
mkdir "$icons"
for n in 16 32 128 256 512; do
  sips -z "$n" "$n" build/icon.png --out "$icons/icon_${n}x$n.png" >/dev/null
  sips -z "$((2*n))" "$((2*n))" build/icon.png --out "$icons/icon_${n}x$n@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$res/FlightLog.icns"
obj=$(mktemp -d)/TileTransport.o
xcrun clang -fobjc-arc -mmacosx-version-min=14.0 -c mac/TileTransport.m -o "$obj"
xcrun swiftc -import-objc-header mac/TileTransport.h "$obj" -lcurl -target "$(uname -m)-apple-macos14.0" -swift-version 5 -whole-module-optimization \
  "$src"/Core/*.swift "$src"/FlightStore.swift "$src"/Views/FlightGlobe.swift mac/*.swift -o "$app/Contents/MacOS/FlightLog"
codesign --force --sign - "$app"
echo "$app"
