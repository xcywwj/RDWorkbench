#!/bin/bash
# RDWorkbench 无 UI 自检（CLI smoke）串行执行器
#
# 这些自检入口都是「启动参数触发 → 打印结果 → 自己退出」的无界面命令，正常以 0/1 退出。
# 本脚本负责：前置安全检查 → 串行逐个执行 → 对输出做关键断言 → 汇总 + 生成报告。
#
# 用法：
#   ./run-tests.sh                    # 离线套件（默认；用一次性数据库，不碰真实库）
#   ./run-tests.sh --offline          # 同上（显式）
#   ./run-tests.sh --online --real-db # 联网/凭证类套件（会读写真实库，必须无实例在跑）
#   ./run-tests.sh --real-db          # 离线套件但读写真实库（会临时应用模块预设并恢复）
#   ./run-tests.sh --allow-running    # 跳过「实例在跑」检查（仅一次性数据库模式允许）
#   ./run-tests.sh --only mail-mime   # 只跑某个用例
#   ./run-tests.sh --list             # 列出用例
#
# 环境变量：
#   WB_BIN             被测二进制，默认 <repo>/RDWorkbench/.build/研发管理工作台.app/Contents/MacOS/研发管理工作台
#   WB_CASE_TIMEOUT    单个用例超时秒数，默认 180
#
# 退出码：0 = 全部通过（跳过不算失败）；1 = 有失败；2 = 环境/安全检查不通过。
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TESTS_DIR="$SCRIPT_DIR"
APP_DIR=$(cd "$TESTS_DIR/.." && pwd)
REPO_ROOT=$(cd "$APP_DIR/.." && pwd)
CACHE_DIR="$TESTS_DIR/.cache"
TMP_DIR="$CACHE_DIR/tmp"
REPORT_MD="$TESTS_DIR/last-report.md"
REPORT_JSON="$TESTS_DIR/last-report.json"

DEFAULT_BIN="$APP_DIR/.build/研发管理工作台.app/Contents/MacOS/研发管理工作台"
WB_BIN=${WB_BIN:-$DEFAULT_BIN}
case "$WB_BIN" in
  /*) ;;
  *) WB_BIN="$REPO_ROOT/$WB_BIN" ;;
esac

MODE=offline
REAL_DB=0
ALLOW_RUNNING=0
ONLY=""
LIST_ONLY=0
CASE_TIMEOUT=${WB_CASE_TIMEOUT:-180}

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --offline) MODE=offline ;;
    --online) MODE=online ;;
    --real-db) REAL_DB=1 ;;
    --allow-running) ALLOW_RUNNING=1 ;;
    --only) shift; ONLY=${1:-} ;;
    --only=*) ONLY=${1#--only=} ;;
    --list) LIST_ONLY=1 ;;
    -h|--help) usage ;;
    *) echo "✗ 未知参数：$1（用 --help 查看用法）" >&2; exit 2 ;;
  esac
  shift
done

die() { echo "✗ $*" >&2; exit 2; }

[ -e "$WB_BIN" ] || die "找不到被测二进制：${WB_BIN}
  需要先构建（本仓库 build.sh 会把产物安装到 /Applications 并重启应用，CI/测试请手动 swiftc 到临时目录）。
  也可以用 WB_BIN=/path/to/研发管理工作台 指定其他二进制。"
[ -x "$WB_BIN" ] || die "二进制不可执行：$WB_BIN（chmod +x）"

if [ "$MODE" = "online" ] && [ "$REAL_DB" -ne 1 ]; then
  die "--online 需要配合 --real-db：联网/凭证类自检依赖用户库里的配置，一次性空库没有凭证。
  这条路径会读写真实数据库，请先确认应用未在运行。"
fi
if [ "$REAL_DB" -eq 1 ] && [ "$ALLOW_RUNNING" -eq 1 ]; then
  die "--real-db 不能和 --allow-running 同时使用：两个实例会锁同一个 SQLite 库。"
fi
command -v pgrep >/dev/null 2>&1 || die "缺少 pgrep（/usr/bin/pgrep），无法做实例检查"
command -v perl >/dev/null 2>&1 || die "缺少 perl，无法统计毫秒耗时"

now_ms() { perl -MTime::HiRes=time -e 'printf "%.0f", time*1000'; }
BIN_MTIME=$(stat -f '%Sm' -t '%Y-%m-%d %H:%M' "$WB_BIN" 2>/dev/null || echo "未知")

# ---------- 前置检查：是否已有实例在跑（两个实例会锁库） ----------
RUNNING_PIDS=$(pgrep -x "研发管理工作台" 2>/dev/null || true)
if [ -n "$RUNNING_PIDS" ]; then
  if [ "$ALLOW_RUNNING" -eq 1 ]; then
    echo "⚠ 检测到已运行的实例（PID: $(printf '%s' "$RUNNING_PIDS" | tr '\n' ' ')），"
    echo "  已指定 --allow-running：本次使用一次性数据库，不会与该实例共用 workbench.db。"
  else
    echo "✗ 检测到研发管理工作台正在运行（PID: $(printf '%s' "$RUNNING_PIDS" | tr '\n' ' ')）。" >&2
    echo "  同时运行两个实例会锁同一个 SQLite 库，自检可能挂起或写坏数据。" >&2
    echo "  请先退出应用再执行；若只想跑一次性数据库的离线自检，可加 --allow-running。" >&2
    exit 2
  fi
fi

mkdir -p "$CACHE_DIR" "$TMP_DIR" || die "无法创建缓存目录 $CACHE_DIR"
# 只在需要做功能探测时生成一次字符串表（旧构建缺少新开关时靠它 SKIP，避免拉起 GUI 挂住）
# /usr/bin/strings 属于 Xcode 工具链：未同意 Xcode 许可时它会静默输出空（只在 stderr 报 license），
# 导致所有 binstr 探测都误判「不支持」而全量 SKIP。因此在 strings 无输出时退回 tr 切分。
STRINGS_TMP="$TMP_DIR/binary-strings.txt"
: >"$STRINGS_TMP"
if command -v strings >/dev/null 2>&1; then
  strings -a "$WB_BIN" >"$STRINGS_TMP" 2>/dev/null || :
fi
if [ ! -s "$STRINGS_TMP" ] && [ -f "$WB_BIN" ]; then
  LC_ALL=C tr -c '[:print:]' '\n' <"$WB_BIN" >"$STRINGS_TMP" 2>/dev/null || : >"$STRINGS_TMP"
fi

# ---------- 数据库隔离 ----------
# 默认把 HOME + CFFIXED_USER_HOME 指到一次性目录：
# DB / vault.key / 附件都落在 $ISO_HOME，绝不读写真实 ~/Library/Application Support/RDWorkbench_lw。
# （CoreFoundation 认 CFFIXED_USER_HOME，applicationSupportDirectory 会跟着走；HOME 用于 ssh/git 等子进程。）
ISO=1
ISO_HOME=""
if [ "$REAL_DB" -eq 1 ]; then
  ISO=0
else
  ISO_HOME=$(mktemp -d "$TMP_DIR/home.XXXXXX") || die "无法创建一次性 HOME"
fi
cleanup() { [ -n "${ISO_HOME:-}" ] && rm -rf "$ISO_HOME"; }
trap cleanup EXIT

# ---------- 用例定义 ----------
C_NAME=(); C_ARGS=(); C_EXPECT=(); C_REJECT=(); C_PROBE=(); C_NOTE=(); C_HOOK=(); C_TIMEOUT=()

add_case() { # name args expect(多条断言用 && 分隔，全部命中才算通过) reject(同样 &&) probe note timeout hook
  C_NAME+=("$1"); C_ARGS+=("$2"); C_EXPECT+=("$3"); C_REJECT+=("$4")
  C_PROBE+=("$5"); C_NOTE+=("$6"); C_TIMEOUT+=("${7:-$CASE_TIMEOUT}"); C_HOOK+=("${8:-}")
}

if [ "$MODE" = "offline" ]; then
  add_case "mail-mime" "--mail-mime-smoke" \
    "SMOKE_MIME result=ALL_PASS" "SMOKE_MIME FAIL" "binstr:SMOKE_MIME result=" \
    "离线解析三封不同编码的邮件（RFC2047/base64/QP/GBK/multipart），不需要网络" 120
  add_case "mail" "--mail-smoke" \
    "SMOKE_MAIL done&&SMOKE_MAIL classify=OK&&SMOKE_MAIL cleanup mails=0" "SMOKE_MAIL classify=MISMATCH" "binstr:SMOKE_MAIL classify=" \
    "邮件导入→分类→统计→草稿/队列→清理（测试数据跑完自删）" 120
  add_case "chat" "--chat-smoke" \
    "SMOKE_CHAT created=&&SMOKE_CHAT afterDelete&&activeExists=true" "" "binstr:SMOKE_CHAT afterDelete" \
    "会话迁移/新建/存取/改名搜索/删除（测试会话跑完自删）" 120
  add_case "ops" "--ops-smoke" \
    "SMOKE_OPS done&&SMOKE_OPS cleaned=true&&SMOKE_OPS insert=ok" "" "binstr:SMOKE_OPS cleaned=" \
    "服务器入库→SSH 调用→操作记录→清理（localhost:22 拒绝连接属于预期）" 120
  add_case "git-digest" "--git-digest" \
    "SMOKE_GIT materialChars=" "" "binstr:SMOKE_GIT materialChars=" \
    "Git 洞察缓存模式（只读，不联网）" 120
  # 本地 Git：临时目录里 init → 探测（空目录/非仓库必须被拒）→ 提交 → 分支 → 合并
  add_case "git-local" "--git-local-smoke" \
    "SMOKE_GIT_LOCAL probe-empty=ok&&SMOKE_GIT_LOCAL probe-plain=ok&&SMOKE_GIT_LOCAL commit=ok&&SMOKE_GIT_LOCAL merge=ok&&SMOKE_GIT_LOCAL done" \
    "SMOKE_GIT_LOCAL FAILED" "binstr:SMOKE_GIT_LOCAL done" \
    "本机 Git：选择文件夹校验（空目录/无 .git 拒绝）→ 状态 → 提交 → 分支 → 合并（临时目录）" 120
  # 工作空间隔离：新建单位空间 → 写入各类数据 → 切回个人不可见 → 切回单位可见 → 清理
  add_case "org" "--org-smoke" \
    "ORG_SMOKE create=ok&&ORG_SMOKE switch=ok&&ORG_SMOKE isolated=ok&&ORG_SMOKE visible=ok&&ORG_SMOKE personal-intact=ok&&ORG_SMOKE done" \
    "ORG_SMOKE FAILED" "binstr:ORG_SMOKE start marker=org-isolation-smoke-v1" \
    "个人/单位空间隔离：项目/任务/日报/仓库/服务器/AI 记忆与会话互不可见（测试空间跑完删除）" 120
  add_case "modules" "--modules" \
    "MODULES count=" "" "run:--modules|MODULES count=" \
    "只读打印当前启用的模块数与名称（需重建二进制后才会出现）" 60
  add_case "module-preset" "--module-preset=全量版" \
    "MODULES applied=全量版&&count=16" "MODULES error=" "run:--module-preset=__probe__|MODULES error=" \
    "应用「全量版」14 模块并恢复原状态（原值读不到时回退为再次应用全量版）" 90 "preset"
  # 技能包导出/导入：zip 落在一次性 HOME 内；导出后立刻导回，验证幂等（added=0 updated=18）
  add_case "skill-pack-export" "" \
    "SKILLPACK export count=" "SKILLPACK export error=" "binstr:SKILLPACK export count=" \
    "导出全部启用技能到隔离临时 zip（不碰真实库/真实目录）" 90 "skillpack-export"
  add_case "skill-pack-import" "" \
    "added=0&&updated=&&rejectedTools=0" "SKILLPACK import error=" "binstr:SKILLPACK import added=" \
    "把刚导出的 zip 原样导回（added=0 updated=16 rejectedTools=0），不写真实库" 90 "skillpack-import"
  add_case "skill-pack-import-idempotent" "" \
    "added=0&&rejectedTools=0" "SKILLPACK import error=" "binstr:SKILLPACK import added=" \
    "第二次导入同一个包，验证幂等（added=0）" 90 "skillpack-import2"
  # 飞书确认卡（多端确认）：不联网，只验协议 + 执行器；会建一条测试任务再自删
  add_case "feishu-confirm" "--feishu-confirm-smoke" \
    "FEISHU_CONFIRM done ok=true&&FEISHU_CONFIRM OK" "FEISHU_CONFIRM FAIL" "binstr:FEISHU_CONFIRM done" \
    "飞书确认卡：入队→卡片按钮→回调解析→执行/忽略→幂等（测试任务跑完自删）" 120 "onlyiso"
  # 简历批量导入：文件名/正文识别岗位 → 建档 → 附件落盘（隔离 HOME，跑完随临时 HOME 删除）
  add_case "resume-batch" "--resume-batch-smoke=<隔离HOME>/resume-batch" \
    "RESUME_BATCH ok=1&&files=3 imported=3 failed=0&&db_candidates=3 db_files=3" "RESUME_BATCH ok=0" "binstr:RESUME_BATCH ok=" \
    "简历批量导入：岗位/姓名识别 → 建档 → 附件复制（3 份 txt，zip 被过滤；一次性数据库）" 120 "resume-batch"
  # 邮件值守（v2.0）：离线注入假模型输出，不联网、不调真实模型
  add_case "autopilot" "--autopilot-smoke" \
    "AUTOPILOT done ok=true&&AUTOPILOT OK" "AUTOPILOT FAIL" "binstr:AUTOPILOT done" \
    "邮件值守：解析容错/分级/自动落库/待确认不落库/幂等/撤销（离线注入假模型）" 120 "onlyiso"
  # 本机能力（终端/Python/文件/网页）：默认关闭拦截 → 开总开关 → 命令/文件/Python/联网拦截 → 审计日志 → 恢复配置
  add_case "local-exec" "--local-exec-smoke" \
    "SMOKE_LOCAL done ok=true&&SMOKE_LOCAL cmd=ok&&SMOKE_LOCAL file=ok&&SMOKE_LOCAL audit_rows=" "SMOKE_LOCAL FAIL" "binstr:SMOKE_LOCAL done" \
    "本机能力：开关拦截/命令/文件读写/Python/联网拦截/审计日志（临时目录 + 隔离 HOME，跑完恢复配置）" 120 "onlyiso"
else
  add_case "git" "--smoke" "SMOKE done" "SMOKE FAIL" "SMOKE done" \
    "真实 Git 仓库（内网 Gitea，需要网络与仓库凭证）" 180
  add_case "ai" "--ai-smoke" "SMOKE_AI done" "SMOKE_AI error=" "SMOKE_AI done" \
    "真实模型调用（需要 AI key，会产生 token 消耗）" 240
  add_case "mail-ai" "--mail-ai-smoke" "SMOKE_MAIL_AI done" "SMOKE_MAIL_AI error=" "SMOKE_MAIL_AI done" \
    "邮件 Agent 真实 AI 链路" 240
  add_case "mail-sync" "--mail-sync-now" "SYNC_NOW" "SYNC_NOW 失败" "SYNC_NOW" \
    "真实 IMAP 同步（会向真实库写入新邮件；没有已配置账户时只打印提示）" 240
  add_case "mail-resync" "--mail-resync" "RESYNC" "RESYNC 错误" "RESYNC" \
    "重置 UID 基准后重拉最近 200 封（真实库写操作）" 300
  add_case "mail-net" "--mail-net-smoke" "SMOKE_NET tls=" "SMOKE_NET FAIL" "SMOKE_NET tls=" \
    "真实连接 QQ/163 IMAP/SMTP 端口验证 TLS（不需要授权码）" 120
  add_case "mail-proto" "--mail-proto-smoke" "SMOKE_PROTO done" "" "SMOKE_PROTO done" \
    "协议级握手与假授权码拒绝验证" 120
  add_case "feishu" "--feishu-smoke" "SMOKE_FEISHU done" "SMOKE_FEISHU error=" "SMOKE_FEISHU done" \
    "飞书长连接（需要 appId/secret，等待 12s 收帧）" 180
  add_case "skill" "--skill-smoke" "SMOKE_SKILL done ok=" "" "SMOKE_SKILL done" \
    "技能包真实运行（可能调用模型；库里没有技能会失败）" 240
  add_case "chief" "--chief-smoke" "SMOKE_CHIEF done" "" "SMOKE_CHIEF done" \
    "总管事一句话（真实模型 + 会真的创建任务，谨慎）" 240
  add_case "sftp" "--sftp-smoke" "SMOKE_SFTP done" "SMOKE_SFTP error=|SMOKE_SFTP no-server" "SMOKE_SFTP done" \
    "服务器 SFTP 上传/下载/清理（需要已配置服务器）" 180
fi

if [ "$ONLY" != "" ]; then
  FOUND=0
  for i in "${!C_NAME[@]}"; do
    [ "${C_NAME[$i]}" = "$ONLY" ] && FOUND=1
  done
  [ "$FOUND" -eq 1 ] || die "没有用例：${ONLY}（用 --list 查看）"
fi

if [ "$LIST_ONLY" -eq 1 ]; then
  echo "模式：${MODE}（$( [ "$ISO" -eq 1 ] && echo "一次性数据库" || echo "真实数据库" )）"
  for i in "${!C_NAME[@]}"; do
    SHOW_ARGS="${C_ARGS[$i]}"
    case "${C_HOOK[$i]}" in
      skillpack-export) SHOW_ARGS="--skill-pack-export=<隔离HOME>/skillpack-test.zip" ;;
      skillpack-import|skillpack-import2) SHOW_ARGS="--skill-pack-import=<隔离HOME>/skillpack-test.zip" ;;
    esac
    [ -z "$SHOW_ARGS" ] && SHOW_ARGS="(skip)"
    printf '  %-26s %-46s %s\n' "${C_NAME[$i]}" "$SHOW_ARGS" "${C_NOTE[$i]}"
  done
  exit 0
fi

# ---------- 工具函数 ----------
# 开关探测：老二进制没有新开关时，直接运行时可能拉起 GUI 并挂住，所以先探测再执行。
#   binstr:<字面量>        在二进制字符串表里找（要求字面量 >15 字节，短字面量会被 Swift 内联）
#   run:<参数>|<输出标记>  用短超时（8s）实跑一次：能结束且命中标记 = 支持；被超时杀掉 = 不支持
# 注意：字符串表先落盘再 grep —— set -o pipefail 下 "strings | grep -q" 会因 grep 提前退出
# 让 strings 收到 SIGPIPE，管道整体返回 141，导致探测永远判为"不支持"。
BIN_STRINGS="$TMP_DIR/binary-strings.txt"
probe_supported() {
  local spec="$1"
  local kind="${spec%%:*}"
  local body="${spec#*:}"
  case "$kind" in
    binstr)
      [ -f "$BIN_STRINGS" ] || return 0
      grep -Fq -- "$body" "$BIN_STRINGS"
      ;;
    run)
      local args="${body%%|*}" marker="${body#*|}" out="$TMP_DIR/probe-${IDX}.log"
      run_iso 8 "$out" "$WB_BIN" ${args}
      grep -Fq -- "$marker" "$out"
      ;;
    *) return 0 ;;
  esac
}

run_with_timeout() { # secs outfile cmd...
  # 用 perl alarm 而不是「bash 后台 sleep + kill」：后者 kill 掉 watchdog 后会留下 sleep 子进程，
  # 它继承 stdout，调用方（CI/终端管道）会一直等不到 EOF，看起来像"脚本卡住了"。
  # perl 的 alarm 在 exec 后仍是进程级定时器，超时会用 SIGALRM 杀掉被测命令（退出码 142）。
  local secs=$1 out=$2; shift 2
  perl -e 'alarm shift; exec @ARGV' "$secs" "$@" >"$out" 2>&1
  local rc=$?
  if [ "$rc" -eq 142 ]; then TIMED_OUT=1; else TIMED_OUT=0; fi
  return "$rc"
}

# 一次性 HOME 模式下用 env 显式导出两个变量（HOME 影响 ssh/git 子进程，CFFIXED_USER_HOME 影响 CF 路径）
run_iso() { # secs outfile cmd...
  local secs=$1 out=$2; shift 2
  if [ "$ISO" -eq 1 ]; then
    run_with_timeout "$secs" "$out" env HOME="$ISO_HOME" CFFIXED_USER_HOME="$ISO_HOME" "$@"
  else
    run_with_timeout "$secs" "$out" "$@"
  fi
}

json_escape() {
  awk 'BEGIN{ORS=""} {
    gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); gsub(/\t/,"\\t"); gsub(/\r/,"");
    if (NR>1) printf "\\n";
    printf "%s", $0
  }'
}

md_cell() { printf '%s' "$1" | tr '\n' ' ' | sed 's/|/\\|/g'; }

# ---------- 执行 ----------
RES_NAME=(); RES_STATUS=(); RES_RC=(); RES_MS=(); RES_REASON=(); RES_HIT=(); RES_LOG=(); RES_CMD=()
TOTAL_START=$(now_ms)
PASS_N=0; FAIL_N=0; SKIP_N=0

echo "============================================================"
echo "RDWorkbench 自检 · 模式=$MODE · 数据库=$( [ "$ISO" -eq 1 ] && echo "一次性（隔离 HOME）" || echo "真实用户库" )"
echo "二进制：$WB_BIN"
echo "构建时间：$BIN_MTIME"
echo "超时：${CASE_TIMEOUT}s/用例；串行执行"
echo "============================================================"

IDX=0
for i in "${!C_NAME[@]}"; do
  NAME=${C_NAME[$i]}
  { [ "$ONLY" != "" ] && [ "$NAME" != "$ONLY" ]; } && continue
  IDX=$((IDX + 1))
  ARGS=()
  [ -n "${C_ARGS[$i]}" ] && read -r -a ARGS <<< "${C_ARGS[$i]}"
  EXPECT=${C_EXPECT[$i]}
  REJECT=${C_REJECT[$i]}
  PROBE=${C_PROBE[$i]}
  NOTE=${C_NOTE[$i]}
  TMO=${C_TIMEOUT[$i]}
  HOOK=${C_HOOK[$i]}
  CMD="${WB_BIN} ${C_ARGS[$i]}"
  LOG="$TMP_DIR/case-${IDX}-${NAME}.log"
  ENVNOTE="隔离 HOME"
  [ "$ISO" -eq 0 ] && ENVNOTE="真实 HOME"

  if [ "$HOOK" = "skillpack-export" ] || [ "$HOOK" = "skillpack-import" ] || [ "$HOOK" = "skillpack-import2" ]; then
    printf '\n[%d] %s\n' "$IDX" "$NAME"
  else
    printf '\n[%d] %s\n    %s\n' "$IDX" "$NAME" "$CMD"
  fi

  # hook: skip（占位/待接线用例）
  if [ "$HOOK" = "skip" ]; then
    echo "    SKIP  ${NOTE}"
    RES_NAME+=("$NAME"); RES_STATUS+=("SKIP"); RES_RC+=("-"); RES_MS+=("0")
    RES_REASON+=("$NOTE"); RES_HIT+=("-"); RES_LOG+=(""); RES_CMD+=("$CMD")
    SKIP_N=$((SKIP_N + 1))
    continue
  fi

  # 技能包用例只在一次性数据库模式跑（导出/导入会写库；真实库模式下跳过，避免污染）
  if { [ "$HOOK" = "skillpack-export" ] || [ "$HOOK" = "skillpack-import" ] || [ "$HOOK" = "skillpack-import2" ] || [ "$HOOK" = "onlyiso" ] || [ "$HOOK" = "resume-batch" ]; } && [ "$ISO" -eq 0 ]; then
    MSG="该用例只在一次性数据库模式运行（--real-db 下跳过，避免写真实库）"
    echo "    SKIP  $MSG"
    RES_NAME+=("$NAME"); RES_STATUS+=("SKIP"); RES_RC+=("-"); RES_MS+=("0")
    RES_REASON+=("$MSG"); RES_HIT+=("-"); RES_LOG+=(""); RES_CMD+=("$CMD")
    SKIP_N=$((SKIP_N + 1))
    continue
  fi

  # 简历批量导入：在一次性 HOME 里造 3 份 txt + 1 个 zip（zip 应被过滤）
  case "$HOOK" in
    resume-batch)
      RESUME_DIR="$ISO_HOME/resume-batch"
      mkdir -p "$RESUME_DIR" || die "无法创建简历测试目录"
      {
        printf '姓名：张三\n求职意向：后端开发工程师\n电话：13800138000\n工作年限：5 年\n'
      } > "$RESUME_DIR/张三-后端开发.txt"
      {
        printf '姓名：李四\n期望职位：前端开发\n电话：13900139000\n'
      } > "$RESUME_DIR/李四-前端开发.txt"
      {
        printf '姓名：王五\n应聘岗位：测试开发\n'
      } > "$RESUME_DIR/王五-测试开发.txt"
      printf 'PK' > "$RESUME_DIR/附件.zip"
      ARGS=("--resume-batch-smoke=$RESUME_DIR")
      ;;
  esac

  # skill-pack：参数里的 zip 路径必须落在一次性 HOME 内
  SKILL_ZIP="$ISO_HOME/skillpack-test.zip"
  case "$HOOK" in
    skillpack-export) ARGS=("--skill-pack-export=$SKILL_ZIP") ;;
    skillpack-import|skillpack-import2)
      if [ ! -f "$SKILL_ZIP" ]; then
        MSG="导出包不存在（skill-pack-export 未成功），跳过导入"
        echo "    SKIP  $MSG"
        RES_NAME+=("$NAME"); RES_STATUS+=("SKIP"); RES_RC+=("-"); RES_MS+=("0")
        RES_REASON+=("$MSG"); RES_HIT+=("-"); RES_LOG+=(""); RES_CMD+=("$CMD")
        SKIP_N=$((SKIP_N + 1))
        continue
      fi
      ARGS=("--skill-pack-import=$SKILL_ZIP") ;;
  esac
  if [ "$HOOK" = "skillpack-export" ] || [ "$HOOK" = "skillpack-import" ] || [ "$HOOK" = "skillpack-import2" ]; then
    # 报告里把一次性 HOME 前缀脱敏，避免出现每次运行都不同的临时路径
    C_ARGS[$i]="${ARGS[*]//$ISO_HOME/<隔离HOME>}"
    CMD="${WB_BIN} ${ARGS[*]//$ISO_HOME/<隔离HOME>}"
    printf '    %s\n' "$CMD"
  fi

  # 功能探测：旧二进制没有该开关时直接 SKIP（不判失败，也不拉起 GUI 卡住）
  if [ -n "$PROBE" ] && ! probe_supported "$PROBE"; then
    MSG="当前二进制未包含该开关（探测字符串「${PROBE}」不存在），重新构建后再跑"
    echo "    SKIP  $MSG"
    RES_NAME+=("$NAME"); RES_STATUS+=("SKIP"); RES_RC+=("-"); RES_MS+=("0")
    RES_REASON+=("$MSG"); RES_HIT+=("-"); RES_LOG+=(""); RES_CMD+=("$CMD")
    SKIP_N=$((SKIP_N + 1))
    continue
  fi

  # module-preset：读原值 → 应用 → 断言 → 恢复
  ORIG_DB=""; ORIG_EXISTS=0; ORIG_VALUE=""
  if [ "$HOOK" = "preset" ]; then
    if [ "$ISO" -eq 1 ]; then
      ORIG_DB="$ISO_HOME/Library/Application Support/RDWorkbench_lw/workbench.db"
    else
      ORIG_DB="$HOME/Library/Application Support/RDWorkbench_lw/workbench.db"
    fi
    if [ -f "$ORIG_DB" ] && command -v sqlite3 >/dev/null 2>&1; then
      ORIG_EXISTS=$(sqlite3 "$ORIG_DB" "SELECT count(*) FROM meta WHERE key='modules_disabled';" 2>/dev/null || echo 0)
      ORIG_VALUE=$(sqlite3 "$ORIG_DB" "SELECT value FROM meta WHERE key='modules_disabled';" 2>/dev/null || true)
      echo "    原始 modules_disabled=${ORIG_VALUE:-(空)}（行数=${ORIG_EXISTS}）"
    else
      echo "    原始 modules_disabled 读不到（库未建立），恢复时将重新应用「全量版」"
    fi
  fi

  START=$(now_ms)
  run_iso "$TMO" "$LOG" "$WB_BIN" "${ARGS[@]+"${ARGS[@]}"}"
  RC=$?
  END=$(now_ms)
  MS=$((END - START))

  STATUS=PASS
  REASON=""
  HIT_TOTAL=0; HIT_OK=0; MISSING=""; BAD=""
  if [ -n "$EXPECT" ]; then
    IFS='&' read -r -a EXP_ARR <<< "${EXPECT//|/&}"
    for pat in "${EXP_ARR[@]}"; do
      [ -z "$pat" ] && continue
      HIT_TOTAL=$((HIT_TOTAL + 1))
      if grep -Fq -- "$pat" "$LOG" 2>/dev/null; then HIT_OK=$((HIT_OK + 1)); else MISSING="${MISSING}${pat}; "; fi
    done
  fi
  if [ -n "$REJECT" ]; then
    IFS='&' read -r -a REJ_ARR <<< "${REJECT//|/&}"
    for pat in "${REJ_ARR[@]}"; do
      [ -z "$pat" ] && continue
      grep -Fq -- "$pat" "$LOG" 2>/dev/null && BAD="${BAD}${pat}; "
    done
  fi
  [ "$HIT_TOTAL" -gt 0 ] && HIT="${HIT_OK}/${HIT_TOTAL}" || HIT="-"

  if [ "$TIMED_OUT" -eq 1 ]; then
    STATUS=FAIL; REASON="超时（>${TMO}s）被终止"
  elif [ "$RC" -ne 0 ]; then
    STATUS=FAIL; REASON="退出码 ${RC}（期望 0）"
  fi
  if [ -n "$MISSING" ]; then
    [ -n "$REASON" ] && REASON="${REASON}；"
    STATUS=FAIL; REASON="${REASON}断言未命中：${MISSING}"
  fi
  if [ -n "$BAD" ]; then
    [ -n "$REASON" ] && REASON="${REASON}；"
    STATUS=FAIL; REASON="${REASON}命中否定断言：${BAD}"
  fi

  # 恢复模块状态（无论断言成败都要恢复）
  if [ "$HOOK" = "preset" ]; then
    RESTORE_LOG="$TMP_DIR/case-${IDX}-${NAME}-restore.log"
    RESTORED=0
    if [ "$ORIG_EXISTS" -gt 0 ] 2>/dev/null; then
      ESCAPED=$(printf '%s' "$ORIG_VALUE" | sed "s/'/''/g")
      if sqlite3 "$ORIG_DB" "UPDATE meta SET value='${ESCAPED}' WHERE key='modules_disabled';" 2>/dev/null; then
        echo "    已恢复原始 modules_disabled=${ORIG_VALUE:-(空)}"
        RESTORED=1
        # 恢复后核对：模块数应与原值一致（真实库可能是裁剪形态，不强制 13）
        if probe_supported "run:--modules|MODULES count="; then
          VERIFY_LOG="$TMP_DIR/case-${IDX}-${NAME}-verify.log"
          run_iso 60 "$VERIFY_LOG" "$WB_BIN" --modules
          echo "    恢复后 modules：$(grep -F 'MODULES' "$VERIFY_LOG" | head -1)"
        fi
      else
        echo "    ⚠ 恢复原始 modules_disabled 失败，请手动检查 meta 表"
        [ "$STATUS" = "PASS" ] && { STATUS=FAIL; REASON="模块状态恢复失败"; }
      fi
    fi
    if [ "$RESTORED" -eq 0 ]; then
      echo "    恢复：重新应用「全量版」"
      run_iso 60 "$RESTORE_LOG" "$WB_BIN" --module-preset=全量版 || true
      VERIFY_LOG="$TMP_DIR/case-${IDX}-${NAME}-verify.log"
      if probe_supported "run:--modules|MODULES count="; then
        run_iso 60 "$VERIFY_LOG" "$WB_BIN" --modules
        if grep -Fq "MODULES count=16" "$VERIFY_LOG"; then
          echo "    恢复后核对：MODULES count=16 ✓"
        else
          echo "    ⚠ 恢复后核对失败：$(grep -F 'MODULES' "$VERIFY_LOG" | head -1)"
          [ "$STATUS" = "PASS" ] && { STATUS=FAIL; REASON="模块状态恢复后核对失败"; }
        fi
      fi
    fi
    echo "    本次输出："
    sed 's/^/      /' "$LOG" | head -20
  fi

  # 打印结果
  case "$STATUS" in
    PASS)
      echo "    PASS  耗时 ${MS}ms"
      PASS_N=$((PASS_N + 1)) ;;
    FAIL)
      echo "    FAIL  耗时 ${MS}ms — ${REASON}"
      echo "    ---- 关键输出尾部 ----"
      if [ -f "$LOG" ]; then tail -25 "$LOG" | sed 's/^/      /'; else echo "      （无输出）"; fi
      FAIL_N=$((FAIL_N + 1)) ;;
  esac

  RES_NAME+=("$NAME"); RES_STATUS+=("$STATUS"); RES_RC+=("$RC"); RES_MS+=("$MS")
  RES_REASON+=("$REASON"); RES_HIT+=("$HIT"); RES_LOG+=("$LOG"); RES_CMD+=("$CMD")
done

TOTAL_END=$(now_ms)
TOTAL_MS=$((TOTAL_END - TOTAL_START))
TOTAL_SEC=$(perl -e "printf '%.2f', ${TOTAL_MS}/1000" 2>/dev/null || echo "?")

# ---------- 汇总 ----------
echo
echo "============================================================"
echo "通过 ${PASS_N} / 失败 ${FAIL_N} / 跳过 ${SKIP_N}（总耗时 ${TOTAL_MS}ms）"
echo "============================================================"
if [ "$FAIL_N" -gt 0 ]; then
  echo "失败用例："
  for i in "${!RES_NAME[@]}"; do
    [ "${RES_STATUS[$i]}" = "FAIL" ] && echo "  - ${RES_NAME[$i]}：${RES_REASON[$i]}"
  done
fi
if [ "$SKIP_N" -gt 0 ]; then
  echo "跳过用例："
  for i in "${!RES_NAME[@]}"; do
    [ "${RES_STATUS[$i]}" = "SKIP" ] && echo "  - ${RES_NAME[$i]}：${RES_REASON[$i]}"
  done
fi

# ---------- 报告 ----------
GEN_AT=$(date "+%Y-%m-%d %H:%M:%S %z")
GEN_AT_UTC=$(date -u "+%Y-%m-%dT%H:%M:%SZ")
DB_DESC=$( [ "$ISO" -eq 1 ] && echo "一次性临时数据库（隔离 HOME，不触碰真实库）" || echo "真实用户数据库" )

{
  echo "# RDWorkbench 自检报告"
  echo
  echo "- 生成时间：${GEN_AT}"
  echo "- 模式：**${MODE}**（数据库：${DB_DESC}）"
  echo "- 二进制：\`${WB_BIN}\`"
  echo "- 二进制构建时间：${BIN_MTIME}"
  echo "- 结果：**通过 ${PASS_N} / 失败 ${FAIL_N} / 跳过 ${SKIP_N}**，总耗时 ${TOTAL_SEC}s"
  echo
  echo "> 离线用例只做本地解析/内存/隔离库操作；联网与凭证类用例仅在 --online --real-db 时执行。"
  echo
  echo "## 用例明细"
  echo
  echo "| # | 用例 | 命令参数 | 状态 | 退出码 | 耗时(ms) | 断言命中 | 说明 |"
  echo "|---|------|----------|------|--------|----------|----------|------|"
  for i in "${!RES_NAME[@]}"; do
    DESC="${C_NOTE[$i]}"
    [ "${RES_STATUS[$i]}" = "SKIP" ] && DESC="${RES_REASON[$i]}"
    printf '| %d | %s | `%s` | %s | %s | %s | %s | %s |\n' \
      "$((i + 1))" "${RES_NAME[$i]}" "$(md_cell "${C_ARGS[$i]}")" \
      "${RES_STATUS[$i]}" "${RES_RC[$i]}" "${RES_MS[$i]}" "${RES_HIT[$i]}" "$(md_cell "$DESC")"
  done
  echo
  if [ "$FAIL_N" -gt 0 ]; then
    echo "## 失败详情"
    echo
    for i in "${!RES_NAME[@]}"; do
      [ "${RES_STATUS[$i]}" = "FAIL" ] || continue
      echo "### ${RES_NAME[$i]}"
      echo
      echo "- 命令：\`${RES_CMD[$i]}\`"
      echo "- 退出码：${RES_RC[$i]}"
      echo "- 失败原因：${RES_REASON[$i]}"
      echo "- 输出尾部（最后 25 行）："
      echo
      echo '```'
      if [ -f "${RES_LOG[$i]}" ]; then tail -25 "${RES_LOG[$i]}"; else echo "（无输出）"; fi
      echo '```'
      echo
    done
  fi
  if [ "$SKIP_N" -gt 0 ]; then
    echo "## 跳过说明"
    echo
    for i in "${!RES_NAME[@]}"; do
      [ "${RES_STATUS[$i]}" = "SKIP" ] || continue
      echo "- **${RES_NAME[$i]}**：${RES_REASON[$i]}"
    done
    echo
  fi
  echo "## 环境"
  echo
  echo "- 系统：$(sw_vers -productName 2>/dev/null) $(sw_vers -productVersion 2>/dev/null) $(uname -m)"
  echo "- 执行方式：串行（同时跑两个实例会锁 SQLite 库）"
  echo "- 原始输出目录：\`${CACHE_DIR}/tmp/\`"
} >"$REPORT_MD"

{
  printf '{\n'
  printf '  "generatedAt": "%s",\n' "$GEN_AT_UTC"
  printf '  "mode": "%s",\n' "$MODE"
  printf '  "database": "%s",\n' "$(printf '%s' "$DB_DESC" | json_escape)"
  printf '  "binary": "%s",\n' "$(printf '%s' "$WB_BIN" | json_escape)"
  printf '  "binaryBuiltAt": "%s",\n' "$(printf '%s' "$BIN_MTIME" | json_escape)"
  printf '  "totalDurationMs": %s,\n' "$TOTAL_MS"
  printf '  "summary": {"pass": %s, "fail": %s, "skip": %s},\n' "$PASS_N" "$FAIL_N" "$SKIP_N"
  printf '  "cases": [\n'
  LAST=$((${#RES_NAME[@]} - 1))
  for i in "${!RES_NAME[@]}"; do
    COMMA=","
    [ "$i" -eq "$LAST" ] && COMMA=""
    TAIL=""
    if [ "${RES_STATUS[$i]}" = "FAIL" ] && [ -f "${RES_LOG[$i]}" ]; then
      TAIL=$(tail -25 "${RES_LOG[$i]}" 2>/dev/null || true)
    fi
    EXIT_JSON="${RES_RC[$i]}"
    [ "$EXIT_JSON" = "-" ] && EXIT_JSON="null"
    printf '    {"name": "%s", "args": "%s", "command": "%s", "status": "%s", "exitCode": %s, "durationMs": %s, "assertionsHit": "%s", "expect": "%s", "reject": "%s", "note": "%s", "failureReason": "%s", "outputTail": "%s"}%s\n' \
      "$(printf '%s' "${RES_NAME[$i]}" | json_escape)" \
      "$(printf '%s' "${C_ARGS[$i]}" | json_escape)" \
      "$(printf '%s' "${RES_CMD[$i]}" | json_escape)" \
      "${RES_STATUS[$i]}" \
      "$EXIT_JSON" \
      "${RES_MS[$i]}" "${RES_HIT[$i]}" \
      "$(printf '%s' "${C_EXPECT[$i]}" | json_escape)" \
      "$(printf '%s' "${C_REJECT[$i]}" | json_escape)" \
      "$(printf '%s' "${C_NOTE[$i]}" | json_escape)" \
      "$(printf '%s' "${RES_REASON[$i]}" | json_escape)" \
      "$(printf '%s' "$TAIL" | json_escape)" \
      "$COMMA"
  done
  printf '  ]\n'
  printf '}\n'
} >"$REPORT_JSON"

echo
echo "报告：$REPORT_MD"
echo "      $REPORT_JSON"

if [ "$FAIL_N" -gt 0 ]; then
  exit 1
fi
exit 0
