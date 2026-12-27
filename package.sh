#!/usr/bin/env bash
# 一键打包：macOS dmg + zip、iOS 未签名 ipa，产物在 dist/。
# 用法：./package.sh          按 package.json 当前版本打包
#       ./package.sh 1.2.0    先 bump 版本号（同步 iOS 工程）再打包
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"

if [[ $# -gt 1 ]]; then echo "用法: ./package.sh [版本号]"; exit 1; fi
if [[ -n "${1:-}" && ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "版本号格式应为 x.y.z，收到: $1"; exit 1
fi
if [[ -n "${1:-}" ]]; then
  python3 - "$1" <<'EOF'
import json, sys
p = "package.json"
d = json.load(open(p))
d["version"] = sys.argv[1]
open(p, "w").write(json.dumps(d, indent=2, ensure_ascii=False) + "\n")
EOF
fi
VER=$(python3 -c "import json; print(json.load(open('package.json'))['version'])")
python3 - "$VER" <<'EOF'
import re, sys
p = "ios/FlightLog.xcodeproj/project.pbxproj"
s = open(p).read()
open(p, "w").write(re.sub(r"MARKETING_VERSION = [^;]+;", "MARKETING_VERSION = %s;" % sys.argv[1], s))
EOF
echo "==> 打包 v${VER}（macOS + iOS，不含 Windows）"

if [[ ! -d node_modules/electron ]]; then
  echo "==> 安装依赖（npmmirror）"
  npm install --registry=https://registry.npmmirror.com
fi

mkdir -p dist
TMP=$(mktemp -d /tmp/flightlog-pack.XXXXXX)
trap 'rm -rf "$TMP"' EXIT

echo "==> macOS dmg + zip（electron-builder，镜像下载）"
ELECTRON_MIRROR=https://npmmirror.com/mirrors/electron/ \
ELECTRON_BUILDER_BINARIES_MIRROR=https://npmmirror.com/mirrors/electron-builder-binaries/ \
npm run dist:mac

if command -v xcodebuild >/dev/null 2>&1; then
  echo "==> iOS 未签名 archive"
  if ! xcodebuild -project ios/FlightLog.xcodeproj -scheme FlightLog -configuration Release \
      -destination "generic/platform=iOS" -archivePath "$TMP/FlightLog.xcarchive" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
      archive >"$TMP/xcodebuild.log" 2>&1; then
    tail -25 "$TMP/xcodebuild.log"; exit 1
  fi
  mkdir -p "$TMP/Payload"
  cp -R "$TMP/FlightLog.xcarchive/Products/Applications/FlightLog.app" "$TMP/Payload/"
  rm -f "$ROOT/dist/FlightLog-$VER-ios.ipa"
  (cd "$TMP" && zip -qry "$ROOT/dist/FlightLog-$VER-ios.ipa" Payload)
else
  echo "!! 未找到 xcodebuild，跳过 iOS 包"
fi

echo "==> 产物："
ls -lh "$ROOT/dist" | grep "$VER" || true
echo "==> 完成。iOS ipa 未签名，安装需 AltStore/Sideloadly 自签或 Xcode 构建；发布到 Releases 另行操作。"