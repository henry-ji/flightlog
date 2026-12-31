#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${FLIGHTLOG_APP_OUTPUT:-$PWD/dist/FlightLog Native.app}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
res="$app/Contents/Resources"
src=ios/FlightLog
mkdir -p "$res" "$app/Contents/MacOS"
cp -R "$src"/{Catalog.json,Globe.metal.txt,LandMask.png,en.lproj,zh-Hans.lproj} "$res/"
cp -R vendor/airlines "$res/"
cp mac/Info.plist "$app/Contents/"
version=$(node -p "require('./package.json').version")
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
icons="$tmp"/FlightLog.iconset
mkdir "$icons"
for n in 16 32 128 256 512; do
  sips -z "$n" "$n" build/icon.png --out "$icons/icon_${n}x$n.png" >/dev/null
  sips -z "$((2*n))" "$((2*n))" build/icon.png --out "$icons/icon_${n}x$n@2x.png" >/dev/null
done
# Pack PNG representations directly, including Retina variants.
node - "$icons" "$res/FlightLog.icns" <<'JS'
const fs = require("node:fs");
const [, , dir, output] = process.argv;
function chunk(tag, data) {
  const header = Buffer.alloc(8);
  header.write(tag);
  header.writeUInt32BE(data.length + 8, 4);
  return Buffer.concat([header, data]);
}
const sizes = [16, 32, 128, 256, 512];
const images = sizes.flatMap((size, i) => {
  const base = dir + "/icon_" + size + "x" + size;
  return [chunk(["icp4","icp5","ic07","ic08","ic09"][i], fs.readFileSync(base + ".png")),
          chunk(["ic11","ic12","ic13","ic14","ic10"][i], fs.readFileSync(base + "@2x.png"))];
});
fs.writeFileSync(output, chunk("icns", Buffer.concat(images)));
JS
obj="$tmp"/TileTransport.o
xcrun clang -fobjc-arc -mmacosx-version-min=14.0 -c mac/TileTransport.m -o "$obj"
xcrun swiftc -import-objc-header mac/TileTransport.h "$obj" -lcurl -target "$(uname -m)-apple-macos14.0" -swift-version 5 -whole-module-optimization \
  "$src"/Core/*.swift "$src"/FlightStore.swift "$src"/Views/FlightGlobe.swift mac/*.swift -o "$app/Contents/MacOS/FlightLog"
codesign --force --sign - "$app"
echo "$app"
