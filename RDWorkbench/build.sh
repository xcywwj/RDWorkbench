#!/bin/bash
# 研发管理工作台 · 本地打包脚本
# 用法：./build.sh        （生成访达可直接双击运行的 .app）
set -e
cd "$(dirname "$0")"

APP_NAME="研发管理工作台-本地版"
OUT=".build"
BIN="$OUT/$APP_NAME"
APP="$OUT/$APP_NAME.app"

# 工具链：优先 Xcode；若 Xcode 许可未同意导致 xcrun/swiftc 不可用，回退到 CommandLineTools
SDK=$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)
SWIFTC=$(xcrun -f swiftc 2>/dev/null || true)
if [ -z "$SDK" ] || [ ! -x "${SWIFTC:-}" ]; then
  echo "→ xcrun 不可用（可能 Xcode 许可未同意），改用 CommandLineTools 工具链"
  SWIFTC="/Library/Developer/CommandLineTools/usr/bin/swiftc"
  SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
fi
if [ ! -x "$SWIFTC" ] || [ ! -d "$SDK" ]; then
  echo "❌ 找不到可用的 Swift 工具链或 SDK（xcrun/swiftc/SDK）"
  exit 1
fi

# Xcode 26 的 Swift 工具链下，不显式传平台插件目录时宏插件（TaskLocal / SwiftUI 状态宏）加载失败（2026-12-19 实测）。
PLUGIN_DIR="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
PLUGIN_FLAGS=()
if [ -d "$PLUGIN_DIR" ]; then
  PLUGIN_FLAGS=(-plugin-path "$PLUGIN_DIR")
fi

mkdir -p "$OUT"

# 源码清单：Sources/App 下按层分目录（App / Core / Model / Data / Service / UI），递归收集
SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find Sources/App -name '*.swift' | sort)
[ "${#SOURCES[@]}" -gt 0 ] || { echo "❌ Sources/App 下没有找到 .swift 源码"; exit 1; }

echo "→ 编译 SwiftUI + SQLite (macOS 原生, arm64，共 ${#SOURCES[@]} 个文件)"
"$SWIFTC" -parse-as-library -swift-version 5 -O \
  -target arm64-apple-macosx14.0 -sdk "$SDK" \
  "${PLUGIN_FLAGS[@]}" \
  "${SOURCES[@]}" \
  -framework SwiftUI -framework AppKit -framework CryptoKit -framework Foundation \
  -framework PDFKit -framework Vision -framework QuartzCore -framework UniformTypeIdentifiers \
  -framework Network -framework Security -framework WebKit -framework UserNotifications \
  -lsqlite3 \
  -o "$BIN"

echo "→ 组装 App 包：$APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>研发管理平台·本地版</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>local.workbench.rd.lw</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>研发管理平台·本地版</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.2.0</string>
    <key>CFBundleVersion</key>
    <string>24</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>用于把会议录音实时转写成文字（系统自带语音识别，免费）</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>用于录制会议音频并转写为会议纪要</string>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

echo "→ 拷贝资源（图标 + 应用内 logo）"
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Assets/AppLogo.png "$APP/Contents/Resources/AppLogo.png"

# 本地单机版：把 workbench-server jar 和 JDK21 裁剪运行时（jlink）打进 app，双击就自带服务。
LW_ROOT=$(cd "$(dirname "$0")/.." && pwd)
LW_SERVER_JAR="${LW_SERVER_JAR:-$LW_ROOT/workbench-server/target/workbench-server-0.1.0-SNAPSHOT.jar}"
LW_JRE_SRC="${LW_JRE_HOME:-$LW_ROOT/.tooling/jre-lw}"
if [ ! -f "$LW_SERVER_JAR" ]; then
    echo "❌ 缺少服务端 jar：$LW_SERVER_JAR（先在 workbench-server 里 mvn -DskipTests package）"
    exit 1
fi
if [ ! -x "$LW_JRE_SRC/bin/java" ]; then
    echo "❌ 缺少裁剪 JRE：$LW_JRE_SRC（用 JDK21 的 jlink 生成，LW_JRE_HOME 可覆盖）"
    exit 1
fi
echo "→ 内嵌服务端 jar 与 JDK21 运行时"
mkdir -p "$APP/Contents/Resources/server"
cp "$LW_SERVER_JAR" "$APP/Contents/Resources/server/workbench-server.jar"
rm -rf "$APP/Contents/Resources/jre"
cp -R "$LW_JRE_SRC" "$APP/Contents/Resources/jre"

# 内置 OpenIDEA 运行时（openidea-server + web/dist）：跟着 app 一起走，不单独安装 OpenIDEA。
# 运行时源目录可用 OPENIDEA_RUNTIME 覆盖；默认用 tools/openidea/install-openidea.sh 装到的缓存目录。
OPENIDEA_RUNTIME="${OPENIDEA_RUNTIME:-$HOME/Library/Caches/RDWorkbench/openidea/runtime}"
if [ -x "$OPENIDEA_RUNTIME/bin/openidea-server" ] && [ -f "$OPENIDEA_RUNTIME/web/dist/index.html" ]; then
    echo "→ 内置 OpenIDEA 运行时（$(du -sh "$OPENIDEA_RUNTIME" | awk '{print $1}')）"
    rm -rf "$APP/Contents/Resources/openidea"
    mkdir -p "$APP/Contents/Resources/openidea/web"
    cp -R "$OPENIDEA_RUNTIME/bin" "$APP/Contents/Resources/openidea/bin"
    cp -R "$OPENIDEA_RUNTIME/web/dist" "$APP/Contents/Resources/openidea/web/dist"
    for f in VERSION LICENSE NOTICE README.md; do
        [ -f "$OPENIDEA_RUNTIME/$f" ] && cp "$OPENIDEA_RUNTIME/$f" "$APP/Contents/Resources/openidea/$f"
    done
else
    echo "⚠️ 未找到 OpenIDEA 运行时（$OPENIDEA_RUNTIME）：代码模块「打开 OpenIDEA」不可用；先跑 tools/openidea/install-openidea.sh"
fi

echo "→ 本地签名（ad-hoc）"
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "  （跳过签名，仍可在本机运行）"

echo "✅ 完成：$(cd "$OUT" && pwd)/$APP_NAME.app"
echo "   双击运行，或拖拽到「应用程序」目录长期使用"

# 自动安装到 /Applications 并重启（避免 .build 里的新包与日常运行的旧版脱节）
INSTALL_DIR="/Applications/$APP_NAME.app"
GUARDIAN_LABEL="local.workbench.rd.lw.guardian"
GUARDIAN_PLIST="$HOME/Library/LaunchAgents/$GUARDIAN_LABEL.plist"
if [ -d "$INSTALL_DIR" ]; then
    echo "→ 同步安装到 /Applications"
    # 覆盖安装前先把旧版留一份备份（仅保留最近一份）
    rm -rf ".build/backup/$APP_NAME.app"
    mkdir -p ".build/backup"
    cp -R "$INSTALL_DIR" ".build/backup/$APP_NAME.app" 2>/dev/null
    # 常驻看护（LaunchAgent）在跑时先摘掉：否则 build 的 pkill 会被 launchd 立刻拉起，
    # 和「覆盖安装 → 重新启动」抢同一份 bundle。
    GUARDIAN_WAS_INSTALLED=0
    if [ -f "$GUARDIAN_PLIST" ]; then
        GUARDIAN_WAS_INSTALLED=1
        launchctl bootout "gui/$(id -u)/$GUARDIAN_LABEL" >/dev/null 2>&1 || true
    fi
    # 正在运行则先退出，覆盖后重新启动（果 script 退出失败时用 pkill 兜底，避免双实例锁库）
    RUNNING=$(pgrep -f "研发管理工作台-本地版.app/Contents/MacOS" || true)
    if [ -n "$RUNNING" ]; then
        osascript -e 'tell application "研发管理工作台-本地版" to quit' >/dev/null 2>&1 || true
        sleep 1
        if pgrep -f "研发管理工作台-本地版.app/Contents/MacOS" >/dev/null 2>&1; then
            pkill -f "研发管理工作台-本地版.app/Contents/MacOS" >/dev/null 2>&1 || true
            sleep 2
        fi
    fi
    rm -rf "$INSTALL_DIR"
    if cp -R "$APP" "$INSTALL_DIR"; then
        if [ "$GUARDIAN_WAS_INSTALLED" = "1" ]; then
            # 装完交回 launchd：RunAtLoad 会直接拉起（受看护，崩溃可自动恢复）
            if launchctl bootstrap "gui/$(id -u)" "$GUARDIAN_PLIST" >/dev/null 2>&1; then
                launchctl kickstart "gui/$(id -u)/$GUARDIAN_LABEL" >/dev/null 2>&1 || true
                echo "   已安装到 /Applications，由 launchd 拉起（常驻看护已恢复）"
            else
                open "$INSTALL_DIR" >/dev/null 2>&1 || true
                echo "   已安装到 /Applications 并重启（看护重新装载失败，下次登录生效）"
            fi
        else
            open "$INSTALL_DIR" >/dev/null 2>&1 || true
            echo "   已安装到 /Applications 并重启"
        fi
    else
        echo "   ⚠️ 安装到 /Applications 失败（可能需要授权），请手动拖拽 .build 里的 app"
    fi
fi

if [ ! -d "$INSTALL_DIR" ]; then
    echo "→ 首次安装到 /Applications"
    if cp -R "$APP" "$INSTALL_DIR"; then
        open "$INSTALL_DIR" >/dev/null 2>&1 || true
        echo "   已安装到 /Applications 并启动"
    else
        echo "   ⚠️ 安装到 /Applications 失败（可能需要授权），请手动拖拽 .build 里的 app"
    fi
fi
