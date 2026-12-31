#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(node -p "require('./package.json').version")
name="FlightLog-$version-mac-$(uname -m)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export FLIGHTLOG_APP_OUTPUT="$tmp/disk/FlightLog Native.app"
bash mac/build.sh
codesign --verify --deep "$FLIGHTLOG_APP_OUTPUT"
ditto -c -k --keepParent "$FLIGHTLOG_APP_OUTPUT" "$tmp/$name.zip"
ln -s /Applications "$tmp/disk/Applications"
hdiutil makehybrid -hfs -hfs-volume-name FlightLog -o "$tmp/base.dmg" "$tmp/disk"
hdiutil convert "$tmp/base.dmg" -format UDZO -o "$tmp/$name.dmg"
hdiutil verify "$tmp/$name.dmg"
mkdir -p dist
mv "$tmp/$name.zip" "$tmp/$name.dmg" dist/
