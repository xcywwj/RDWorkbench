#!/bin/bash
# 生成 app 内嵌的 JDK21 裁剪运行时（jlink）。
# 用法：LW_JAVA_HOME=/path/to/jdk-21 ./scripts/build-jre.sh
#       输出默认 <repo>/.tooling/jre-lw（可用 LW_JRE_HOME 改）；build.sh 默认从那里拷。
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
JAVA_HOME_21="${LW_JAVA_HOME:-${JAVA_HOME:-}}"
if [ ! -x "$JAVA_HOME_21/bin/jlink" ]; then
    echo "需要 JDK 21：请设置 LW_JAVA_HOME 指向 JDK21 的目录（要有 bin/jlink）" >&2
    exit 1
fi
OUT="${LW_JRE_HOME:-$ROOT/.tooling/jre-lw}"
MODULES="java.base,java.logging,java.xml,java.naming,java.sql,java.management,java.instrument,java.desktop,java.net.http,java.security.jgss,java.security.sasl,java.transaction.xa,java.rmi,java.scripting,java.compiler,jdk.crypto.ec,jdk.crypto.cryptoki,jdk.unsupported,jdk.zipfs,jdk.jfr,jdk.incubator.vector"
rm -rf "$OUT"
"$JAVA_HOME_21/bin/jlink" --add-modules "$MODULES" --strip-debug --no-man-pages --no-header-files --compress=zip-6 --output "$OUT"
echo "已生成：$OUT"
