#!/bin/bash
# RDWorkbench 全量类型检查（不产出二进制、不改源码、不安装）
#
# 用法：./typecheck.sh
# 退出码：0 = 通过；1 = 有编译错误；2 = 环境不满足（缺 swiftc/SDK）
#
# 说明：本工程是 swiftc 直编译（无 SwiftPM 测试目标），全量源码一起 typecheck
# 能抓到单个文件改动引起的跨文件签名不一致，是 CI 和 pre-commit 的第一道门。
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
APP_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
CACHE_DIR="$SCRIPT_DIR/.cache"
LOG="$CACHE_DIR/typecheck.log"
mkdir -p "$CACHE_DIR/modulecache" || { echo "✗ 无法创建缓存目录 $CACHE_DIR" >&2; exit 2; }

SWIFTC=$(xcrun -f swiftc 2>/dev/null || command -v swiftc 2>/dev/null || true)
SDK=$(xcrun --show-sdk-path 2>/dev/null || true)
# 与 build.sh 一致：Xcode 许可未同意时 xcrun 不可用，回退到 CommandLineTools 工具链
if [ -z "$SDK" ] || [ ! -d "$SDK" ] || [ -z "$SWIFTC" ] || [ ! -x "$SWIFTC" ]; then
  SWIFTC="/Library/Developer/CommandLineTools/usr/bin/swiftc"
  SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
  echo "→ xcrun 不可用（可能 Xcode 许可未同意），改用 CommandLineTools 工具链"
fi
[ -x "$SWIFTC" ] || { echo "✗ 未找到 swiftc（需要 Xcode Command Line Tools：xcode-select --install）" >&2; exit 2; }
[ -d "$SDK" ] || { echo "✗ 缺少 macOS SDK（$SDK）" >&2; exit 2; }

# 源码清单：Sources/App 按层分目录，递归收集（排好序，日志与缓存稳定）
FILES=()
while IFS= read -r f; do FILES+=("$f"); done < <(find "$APP_DIR/Sources/App" -name '*.swift' | sort)
[ "${#FILES[@]}" -gt 0 ] || { echo "✗ 未找到源码：$APP_DIR/Sources/App/**/*.swift" >&2; exit 2; }

TARGET="$(uname -m)-apple-macosx14.0"
# Xcode 26 的 Swift 工具链下，-typecheck 找不到 SwiftUIMacros（State 等宏）插件；
# 显式把平台插件目录传进去（2026-12-19 实测）。目录不存在时保持原参数不变。
PLUGIN_DIR="$(dirname "$(dirname "$SDK")")/usr/lib/swift/host/plugins"
if [ ! -f "$PLUGIN_DIR/libSwiftUIMacros.dylib" ]; then
  PLUGIN_DIR="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
fi
PLUGIN_FLAG=()
[ -d "$PLUGIN_DIR" ] && PLUGIN_FLAG=(-plugin-path "$PLUGIN_DIR")
START=$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')
"$SWIFTC" -parse-as-library -typecheck -swift-version 5 \
  -target "$TARGET" -sdk "$SDK" -module-cache-path "$CACHE_DIR/modulecache" \
  "${PLUGIN_FLAG[@]}" "${FILES[@]}" \
  >"$LOG" 2>&1
RC=$?
END=$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')
MS=$((END - START))

if [ "$RC" -ne 0 ]; then
  echo "✗ 类型检查失败（${#FILES[@]} 个源文件，耗时 ${MS}ms）" >&2
  grep -E "error:" "$LOG" | head -30 >&2
  echo "  完整日志：$LOG" >&2
  exit 1
fi

echo "✓ 类型检查通过（${#FILES[@]} 个源文件，耗时 ${MS}ms；警告 $(grep -c 'warning:' "$LOG") 条）"
exit 0
