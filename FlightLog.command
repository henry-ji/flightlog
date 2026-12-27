#!/bin/bash
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$(dirname "$0")"
for tool in python3 node npm xcodebuild zip; do
  command -v "$tool" >/dev/null || { echo "缺少工具 $tool"; exit 1; }
done
bash -n ./package.sh
xcrun --sdk iphoneos --show-sdk-path >/dev/null
if [[ "${1:-}" == "--check" ]]; then
  echo "FlightLog $(node -p "require('./package.json').version") 打包环境检查通过"
  exit 0
fi
bash ./package.sh "$@"
open "$PWD/dist"
