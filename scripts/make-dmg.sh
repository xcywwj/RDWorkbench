#!/bin/bash
# 把已构建好的 研发管理工作台-本地版.app 打成可分发的 dmg（内含 Applications 快捷方式）。
# 用法：./scripts/make-dmg.sh [输出目录，默认 ./dist]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP="$ROOT/RDWorkbench/.build/研发管理工作台-本地版.app"
OUT="${1:-$ROOT/dist}"
[ -d "$APP" ] || { echo "找不到 app：$APP（先在 RDWorkbench 跑 ./build.sh）" >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
STAGE="$ROOT/RDWorkbench/.build/dmg-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE" "$OUT"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/研发管理工作台-本地版-${VERSION}-arm64.dmg"
hdiutil create -volname "研发管理工作台-本地版" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
echo "已生成：$DMG"
