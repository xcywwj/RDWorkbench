#!/bin/bash
# RDWorkbench 纯逻辑单测：把「全量 App 源码（排除 main.swift）+ UnitTests.swift」编译成一个
# 临时命令行二进制后运行。只调用纯函数：不启动 UI、不打开 workbench.db、不联网。
#
# 用法：
#   ./run-unit-tests.sh            # 编译（源码未变则复用缓存）+ 运行
#   ./run-unit-tests.sh --rebuild  # 强制重新编译
#   ./run-unit-tests.sh --keep     # 保留编译产物与日志（默认也保留在 tests/.cache）
#
# 退出码：0 = 全部通过；1 = 有失败/编译失败/环境不满足。
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TESTS_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
APP_DIR=$(cd "$TESTS_DIR/.." && pwd)
REPO_ROOT=$(cd "$APP_DIR/.." && pwd)
CACHE_DIR="$TESTS_DIR/.cache"
BIN="$CACHE_DIR/unit-tests-bin"
HASH_FILE="$CACHE_DIR/unit-tests.sha256"
BUILD_LOG="$CACHE_DIR/unit-build.log"
RUN_LOG="$CACHE_DIR/unit-run.log"

FORCE_REBUILD=0
for arg in "$@"; do
  case "$arg" in
    --rebuild) FORCE_REBUILD=1 ;;
    --keep) ;;
    -h|--help)
      sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "未知参数：${arg}（可用 --rebuild / --keep / --help）" >&2; exit 2 ;;
  esac
done

die() { echo "✗ $*" >&2; exit 1; }

mkdir -p "$CACHE_DIR/modulecache" "$CACHE_DIR/tmp" || die "无法创建缓存目录 $CACHE_DIR"

SWIFTC=$(xcrun -f swiftc 2>/dev/null || command -v swiftc 2>/dev/null || true)
SDK=$(xcrun --show-sdk-path 2>/dev/null || true)
# 与 build.sh 一致：Xcode 许可未同意时 xcrun 不可用，回退到 CommandLineTools 工具链
if [ -z "$SDK" ] || [ ! -d "$SDK" ] || [ -z "$SWIFTC" ] || [ ! -x "$SWIFTC" ]; then
  SWIFTC="/Library/Developer/CommandLineTools/usr/bin/swiftc"
  SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
  echo "→ xcrun 不可用（可能 Xcode 许可未同意），改用 CommandLineTools 工具链"
fi
[ -x "$SWIFTC" ] || die "未找到 swiftc（需要 Xcode Command Line Tools：xcode-select --install）"
[ -d "$SDK" ] || die "缺少 macOS SDK（$SDK）"

# 源码清单：Sources/App 按层分目录递归收集，排除 main.swift（里面有 @main App 入口，会和本测试的 @main 冲突）
SOURCE_FILES=()
while IFS= read -r f; do
  [ "$(basename "$f")" = "main.swift" ] && continue
  SOURCE_FILES+=("$f")
done < <(find "$APP_DIR/Sources/App" -name '*.swift' | sort)
[ "${#SOURCE_FILES[@]}" -gt 0 ] || die "未找到源码：$APP_DIR/Sources/App/**/*.swift"
[ -f "$SCRIPT_DIR/UnitTests.swift" ] || die "缺少 $SCRIPT_DIR/UnitTests.swift"

# 快照目录是「平铺」的（编译时只认 basename），因此要求全工程 .swift 文件名唯一，重名会互相覆盖
DUP_NAMES=$(printf '%s\n' "${SOURCE_FILES[@]}" | awk -F/ '{print $NF}' | sort | uniq -d)
[ -z "$DUP_NAMES" ] || die "源码里有重名文件（快照会互相覆盖），请改文件名：$DUP_NAMES"

# 编译前把源码快照到缓存目录：源码目录可能正被其他 agent/编辑器改动，
# 直接对工作区编译会报 "input file ... was modified during the build"。
SNAP_DIR="$CACHE_DIR/srcsnapshot"
prepare_snapshot() {
  rm -rf "$SNAP_DIR"
  mkdir -p "$SNAP_DIR" || die "无法创建源码快照目录 $SNAP_DIR"
  FILES=()
  for f in "${SOURCE_FILES[@]}"; do
    cp "$f" "$SNAP_DIR/" || die "复制源码快照失败：$f"
    FILES+=("$SNAP_DIR/$(basename "$f")")
  done
  cp "$SCRIPT_DIR/UnitTests.swift" "$SNAP_DIR/UnitTests.swift" || die "复制 UnitTests.swift 失败"
}

# 目标架构跟随当前机器（Apple Silicon → arm64，Intel → x86_64），避免写死 arm64 在 Intel runner 上失败
TARGET="$(uname -m)-apple-macosx14.0"
FLAGS=(-parse-as-library -swift-version 5 -Onone -target "$TARGET" -sdk "$SDK"
       -module-cache-path "$CACHE_DIR/modulecache")
# Xcode 26 的 Swift 工具链下，-Onone 编译找不到 SwiftUIMacros 插件（State 等宏）；
# 显式把平台插件目录传进去（2026-12-19 实测）。
PLUGIN_DIR="$(dirname "$(dirname "$SDK")")/usr/lib/swift/host/plugins"
if [ ! -f "$PLUGIN_DIR/libSwiftUIMacros.dylib" ]; then
  PLUGIN_DIR="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
fi
[ -d "$PLUGIN_DIR" ] && FLAGS+=(-plugin-path "$PLUGIN_DIR")
FRAMEWORKS=(-framework SwiftUI -framework AppKit -framework CryptoKit -framework Foundation
            -framework PDFKit -framework Vision -framework QuartzCore -framework UniformTypeIdentifiers
            -framework Network -framework Security -framework WebKit -framework UserNotifications
            -lsqlite3)

# 编译指纹：源码内容 + 测试文件 + swiftc 版本 + 关键编译参数
compute_hash() {
  {
    "$SWIFTC" --version 2>/dev/null
    printf '%s\n' "$TARGET" "-Onone" "-parse-as-library"
    shasum -a 256 "${FILES[@]}" "$SNAP_DIR/UnitTests.swift"
  } | shasum -a 256 | awk '{print $1}'
}

prepare_snapshot
HASH=$(compute_hash)
NEED_BUILD=1
if [ "$FORCE_REBUILD" -eq 0 ] && [ -x "$BIN" ] && [ -f "$HASH_FILE" ] && [ "$(cat "$HASH_FILE")" = "$HASH" ]; then
  NEED_BUILD=0
fi

if [ "$NEED_BUILD" -eq 1 ]; then
  echo "→ 编译单测二进制（${#FILES[@]} 个源文件 + UnitTests.swift，首次约 30-60s）…"
  START=$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')
  "$SWIFTC" "${FLAGS[@]}" "${FILES[@]}" "$SNAP_DIR/UnitTests.swift" "${FRAMEWORKS[@]}" -o "$BIN" >"$BUILD_LOG" 2>&1
  RC=$?
  END=$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')
  if [ "$RC" -ne 0 ]; then
    echo "✗ 编译失败（耗时 $((END - START))ms），错误摘录：" >&2
    grep -E "error:" "$BUILD_LOG" | head -20 >&2
    echo "  完整日志：$BUILD_LOG" >&2
    exit 1
  fi
  printf '%s' "$HASH" > "$HASH_FILE"
  echo "✓ 编译通过（耗时 $((END - START))ms）"
else
  echo "→ 复用缓存二进制（源码未变化；要强制重编加 --rebuild）"
fi

# 一次性 HOME：SecretVault 会把 vault.key 写进 Application Support，必须重定向到临时目录，
# 否则会在用户真实目录生成/读取密钥（这也是单元测试里能安全覆盖 seal/open 的前提）。
ISO_HOME=$(mktemp -d "$CACHE_DIR/tmp/home.XXXXXX") || die "无法创建临时 HOME"
cleanup() { [ -n "${ISO_HOME:-}" ] && rm -rf "$ISO_HOME"; }
trap cleanup EXIT

echo "→ 运行单测（隔离 HOME：${ISO_HOME}）"
START=$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')
# perl alarm 做 180s 超时（不会像 bash watchdog 那样泄漏 sleep 子进程、挂住调用方的管道）
CFFIXED_USER_HOME="$ISO_HOME" perl -e 'alarm shift; exec @ARGV' 180 "$BIN" >"$RUN_LOG" 2>&1
RC=$?
END=$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')
if [ "$RC" -eq 142 ]; then
  echo "✗ 单测执行超过 180s，已终止（SIGALRM）" >&2
fi

cat "$RUN_LOG"

RESULT=$(grep -E '^UNIT RESULT ' "$RUN_LOG" | tail -1)
if [ -z "$RESULT" ]; then
  echo >&2
  echo "✗ 单测没有输出 UNIT RESULT（可能崩溃/超时），完整输出：$RUN_LOG" >&2
  tail -20 "$RUN_LOG" >&2
  exit 1
fi
PASS=$(printf '%s' "$RESULT" | sed -n 's/.*pass=\([0-9]*\).*/\1/p')
FAIL=$(printf '%s' "$RESULT" | sed -n 's/.*fail=\([0-9]*\).*/\1/p')
SKIP=$(printf '%s' "$RESULT" | sed -n 's/.*skip=\([0-9]*\).*/\1/p')
PASS=${PASS:-0}; FAIL=${FAIL:-0}; SKIP=${SKIP:-0}

echo
echo "通过 ${PASS} / 失败 ${FAIL} / 跳过 ${SKIP}（耗时 $((END - START))ms）"
if [ "$FAIL" -gt 0 ]; then
  echo "失败断言："
  grep '^  FAIL' "$RUN_LOG" | sed 's/^  /  - /'
fi
if [ "$PASS" -eq 0 ] && [ "$FAIL" -eq 0 ]; then
  echo "✗ 没有执行任何断言（0 通过 0 失败），视为失败" >&2
  exit 1
fi
if [ "$RC" -ne 0 ] || [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
