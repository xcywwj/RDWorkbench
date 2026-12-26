# RDWorkbench 自动化测试与 CI 骨架

本目录给「研发管理工作台」（macOS 原生 SwiftUI，swiftc 直编译、无 SwiftPM 测试目标）提供三件事：

1. **纯逻辑单测**：把全量源码 + 断言脚本编译成临时命令行二进制，只测不依赖 UI / 数据库 / 网络的纯函数；
2. **CLI 自检套件**：串行执行已有的 20 多个「启动参数触发 → 打印 → 自行退出」的无 UI 入口，对输出做关键断言，生成报告；
3. **CI / pre-commit**：全量 `swiftc -typecheck` + 单测 + 离线自检。

> 约束：本目录**不改任何 `.swift` 源码**，不执行 `build.sh`（它会安装到 `/Applications` 并重启应用）。
> 所有测试产物都在 `tests/.cache/`（已 gitignore）。

---

## 0. 目录

```
RDWorkbench/tests/
├── README.md               # 本文件
├── typecheck.sh            # 全量 swiftc -typecheck（CI / pre-commit 第一道门）
├── run-tests.sh            # CLI 自检套件（串行、隔离数据库、断言、生成报告）
├── pre-commit              # git pre-commit 钩子示例
├── unit/
│   ├── UnitTests.swift     # 断言脚本（@main，共 475 条断言）
│   └── run-unit-tests.sh   # 编译 + 运行单测，输出「通过 X / 失败 Y」
├── last-report.md          # run-tests.sh 生成（最近一次运行）
├── last-report.json        # 同上，机器可读
└── .cache/                 # 二进制/模块缓存/单用例原始输出（不入库）
```

---

## 1. 快速开始

```bash
cd RDWorkbench/tests

./typecheck.sh                     # 全量类型检查（约 15-25s）
./unit/run-unit-tests.sh           # 纯逻辑单测（首次编译约 30-40s，之后源码未变走缓存 ~1s）
./run-tests.sh --offline           # 离线 CLI 自检（需要已构建的二进制，见下）
```

`./run-tests.sh --offline` 默认使用仓库里**已构建**的二进制：

```
RDWorkbench/.build/研发管理工作台.app/Contents/MacOS/研发管理工作台
```

可用 `WB_BIN=/path/to/研发管理工作台` 指定其他二进制（CI 里就指向 `$RUNNER_TEMP` 的临时编译产物）。

---

## 2. `typecheck.sh`

* 对 `RDWorkbench/Sources/App/**/*.swift`（递归收集，含 `main.swift`）跑一次 `swiftc -parse-as-library -typecheck`；
* 目标架构跟随机器（`arm64` / `x86_64`），SDK 用 `xcrun --show-sdk-path`；
* 不产出二进制、不安装、不改源码；日志在 `tests/.cache/typecheck.log`；
* 退出码：0 通过 / 1 有编译错误 / 2 环境不满足（缺 swiftc 或 SDK）。

## 3. 纯逻辑单测（`tests/unit/`）

### 3.1 为什么这样编译

本仓库没有 SwiftPM 测试目标，被测函数又互相依赖：

* `MailMime` 依赖 `DateUtil`（在 `Core/DateUtil.swift`）和 `MailWire`（在 `Service/Mail/MailNet.swift`）；
* `GitService.parseDiff` 所在的 `Service/Git/GiteaService.swift` 依赖 `RepoItem` / `GitFileStat`（在 `Model/GitModels.swift`）；
* `Core/Database/*` 与 `Data/*` 自身也 import SQLite3、引用 `SecretVault` 等，**无法单独编译**。

所以 `run-unit-tests.sh` 的做法是：**全量源码（排除 `main.swift`）+ `UnitTests.swift`** 一起编译成一个临时命令行二进制。这样测的是真实源码、不需要任何 stub，也不会因为某个文件单独编译不了而漏测。为避免编译过程中其他编辑器/agent 改动源码导致 `input file was modified during the build`，脚本会先把源码快照到 `tests/.cache/srcsnapshot/` 再编译，并用快照内容哈希做缓存。

* 编译参数：`-parse-as-library -swift-version 5 -Onone -target $(uname -m)-apple-macosx14.0`；
* 运行环境：`CFFIXED_USER_HOME=<一次性目录>`（见 4.2），保证 `SecretVault` 的 `vault.key` 不会写进真实 `~/Library`；
* 输出：每条断言 `PASS/FAIL/SKIP`，失败打印 `want=... got=...`；汇总 `UNIT RESULT pass=N fail=M skip=K`；
* 退出码：0 全部通过 / 1 有失败或编译失败。

### 3.2 覆盖的纯函数（475 条断言）

| 目标 | 覆盖内容 |
|---|---|
| `SecretVault`（AES-GCM 凭据加密） | `prefix`/`isSealed`/`metaKeys`；`seal→open` 往返；密文带 `enc:v1:` 前缀；重复 `seal` 不二次加密；空串/老明文原样 `open`；篡改/截断/非法 base64 返回空串；`vault.key` 权限 `0600` |
| `MailMime` | RFC2047 编码头（`=?...?B?`、`?Q?`，UTF-8 与 GBK）；base64 解码（忽略换行）；quoted-printable（含软换行 `=` CRLF）；GBK/GB18030/UTF-8/ISO-8859-1 字符集；头折行展开；头/体拆分；`boundary`/`charset` 参数；地址解析；邮件日期；multipart/alternative 取正文 + 保留 HTML；GBK base64 分段；只有 HTML 时降级纯文本；空主题/空正文兜底；HTML→纯文本（去 style、实体、`<br>`/`<p>` 换行、空白折叠） |
| `GitService.parseDiff` | 多文件 diff 的增/删行统计；`b/` 前缀取文件名；无 `b/` 时 `unknown`；`---/+++`、`new file`、`Binary files` 头行不计入行数；空 diff |
| `DateUtil` | `today`/`now` 格式；`day(0/1/7)` 与 `Calendar` 对齐；`parse`（两种格式与非法值）；`relative`（无法解析原样返回、3 小时前）；`fmt` 往返 |
| `TaskStatus` | `all`/`open` 精确集合与顺序、包含关系、去重、`TaskItem().status` 默认值合法 |
| `MDParser`（`MarkdownView.swift` 里的纯解析部分） | 空文本；H1/H3；`#` 后无空格按段落；代码块（含语言）；混合文档 9 个块的顺序；块 `key` 唯一；段落多行合并；连续列表合并（无序/有序）；连续引用；表格表头+多行；分割线；首块不产生分割线 |

### 3.3 明确没覆盖的部分（不假装通过）

| 没覆盖 | 原因 |
|---|---|
| `ChiefAgent.normalizeDate`（「今天/明天/N天后/2026-10-30」归一化） | 它是 `ChiefAgent` 里的 **`private static`**，文件外不可调用；不改源码就测不到。已用 `DateUtil.day/parse` 覆盖它依赖的底层换算，归一化本身由在线 `--chief-smoke` 端到端覆盖。 |
| `SecretVault` 密钥相关断言 | 只在 `CFFIXED_USER_HOME` 隔离生效时执行；检测到会写真实目录时打印 `SKIP` 并说明原因（绝不污染用户 `vault.key`）。`run-unit-tests.sh` 已强制隔离，正常不会跳过。 |
| SwiftUI/AppKit 视图、`MarkdownView` 渲染 | 需要 UI 运行时；只测了 `MDParser` 解析结果。 |
| `DB`/`Store`/迁移、真实 SQLite 读写 | 需要真实库与锁，属集成测试；由 `--chat-smoke`/`--mail-smoke`/`--modules` 等集成用例覆盖。 |
| 网络/凭证链路（IMAP/SMTP/AI/飞书/Git/SFTP） | 单测原则是不联网；由 `run-tests.sh --online --real-db`（手动）覆盖。 |
| `SkillPack` 导入导出 | 逻辑上依赖 SQLite/zip，单测不重复造；由离线集成用例 `skill-pack-*` 覆盖（见 5.1）。 |
| 简历批量导入写库 | 建档/附件复制依赖 SQLite 与文件系统，单测只覆盖岗位识别；由集成用例 `resume-batch` 覆盖（见 4.3）。 |

## 4. `run-tests.sh`：CLI 自检套件

### 4.1 两种模式

| 模式 | 命令 | 数据库 | 联网/凭证 | 用途 |
|---|---|---|---|---|
| 离线（默认） | `./run-tests.sh --offline` | 默认**一次性临时库**（隔离 HOME） | 否 | CI 与日常回归 |
| 在线 | `./run-tests.sh --online --real-db` | 真实用户库 | 是 | 手动验证 Git/AI/邮件/飞书/SFTP |

```bash
./run-tests.sh --list                              # 列出用例
./run-tests.sh --offline                           # 全部离线用例
./run-tests.sh --offline --only mail-mime          # 只跑一条
./run-tests.sh --offline --real-db                 # 离线用例但读写真实库（谨慎）
./run-tests.sh --offline --allow-running           # 应用开着也跑（仍用一次性库）
WB_BIN=/tmp/wb bash ./run-tests.sh --offline       # 指定被测二进制
WB_CASE_TIMEOUT=300 bash ./run-tests.sh --offline  # 单用例超时（默认 180s）
```

退出码：`0` 全部通过（SKIP 不算失败）/ `1` 有失败 / `2` 环境或安全检查不通过。

### 4.2 安全设计（为什么不会碰坏真实数据）

1. **串行执行**：所有用例一条一条跑。两个实例同时打开会锁同一个 SQLite 库。
2. **实例检查**：启动时 `pgrep -x 研发管理工作台`，发现应用在跑就**拒绝执行**（exit 2）。
   `--allow-running` 可跳过该检查，但**只允许和一次性数据库一起用**；`--real-db` + `--allow-running` 会被直接拒绝。
3. **默认数据库隔离**：每个进程都带 `CFFIXED_USER_HOME=<一次性目录>` + `HOME=<同一目录>` 启动：
   * `CFFIXED_USER_HOME` 让 CoreFoundation 的 `applicationSupportDirectory` 指向临时目录 → `workbench.db`、`vault.key`、附件全部隔离；
   * `HOME` 影响 `ssh`/`git` 等子进程读写 `~/.ssh`、`~/.gitconfig` 等；
   * 该目录在用例结束后删除。**注意**：只设 `HOME` 是不够的（`NSHomeDirectory()` 不认 `HOME`），必须用 `CFFIXED_USER_HOME`。
4. **断言按输出做**：每个用例断言的是稳定标记（如 `SMOKE_MIME result=ALL_PASS`、`SMOKE_MAIL done`、`MODULES count=`、`SKILLPACK export count=`），而不是“退出码 0 就算过”。多条断言用 `&&` 分隔，**全部命中**才算通过；`reject` 列表命中任意一条即失败。
5. **旧二进制不判失败**：新开关（`--modules`/`--module-preset`/`--skill-pack-*`）先探测；当前二进制没有该开关时打印 `SKIP`（并说明需重新构建），不会拉起 GUI 卡住，也不会误报失败。

### 4.3 离线用例清单（当前 16 条，全部离线、低副作用）

| # | 用例 | 命令 | 关键断言 | 说明 |
|---|------|------|----------|------|
| 1 | mail-mime | `--mail-mime-smoke` | `SMOKE_MIME result=ALL_PASS` | 离线解析 3 封不同编码邮件 + IMAP FETCH 解码 |
| 2 | mail | `--mail-smoke` | `SMOKE_MAIL done`、`classify=OK`、`cleanup mails=0` | 导入→分类→统计→草稿/队列→清理（自删测试数据） |
| 3 | chat | `--chat-smoke` | `SMOKE_CHAT created=`、`afterDelete`、`activeExists=true` | 会话迁移/存取/改名搜索/删除（自删测试会话） |
| 4 | ops | `--ops-smoke` | `SMOKE_OPS insert=ok`、`cleaned=true`、`done` | 服务器入库→SSH 调用→操作记录→清理；`localhost:22` 拒绝连接属预期 |
| 5 | git-digest | `--git-digest` | `SMOKE_GIT materialChars=` | Git 洞察缓存模式，只读不联网 |
| 6 | modules | `--modules` | `MODULES count=` | 纯读打印启用模块（当前 14 个） |
| 7 | module-preset | `--module-preset=全量版` | `MODULES applied=全量版`、`count=16` | 应用预设 → 断言 → **恢复原状态**（见 5.3） |
| 8 | skill-pack-export | `--skill-pack-export=<隔离HOME>/skillpack-test.zip` | `SKILLPACK export count=` | 导出全部启用技能到一次性目录 |
| 9 | skill-pack-import | `--skill-pack-import=<同一个 zip>` | `added=0`、`updated=`、`rejectedTools=0` | 导出的包原样导回，写隔离库 |
| 10 | skill-pack-import-idempotent | 同上，再导入一次 | `added=0`、`rejectedTools=0` | 幂等验证（第二次导入不再新增） |
| 11 | feishu-confirm | `--feishu-confirm-smoke` | `FEISHU_CONFIRM done ok=true`、（无 `FAIL` 行） | 飞书确认卡（多端确认）：入队→卡片按钮→回调解析→点执行落库／点忽略不落库→重复点不重复建单；不联网，测试任务跑完自删 |
| 12 | autopilot | `--autopilot-smoke` | `AUTOPILOT done ok=true` | 邮件值守：解析容错/分级/自动落库/幂等/撤销（离线注入假模型） |
| 13 | local-exec | `--local-exec-smoke` | `SMOKE_LOCAL done ok=true` | 本机能力：开关拦截/命令/文件/Python/联网拦截/审计（临时目录 + 隔离 HOME） |
| 14 | resume-batch | `--resume-batch-smoke=<隔离HOME>/resume-batch` | `RESUME_BATCH ok=1`、`files=3 imported=3 failed=0`、`db_candidates=3 db_files=3` | 简历批量导入：文件名/正文识别岗位与姓名 → 建档 → 附件复制；zip 被过滤 |
| 15 | git-local | `--git-local-smoke` | `SMOKE_GIT_LOCAL probe-empty=ok`、`probe-plain=ok`、`commit=ok`、`merge=ok`、`done` | 本机 Git：临时目录 init → 空目录/非仓库拒绝 → 提交 → 分支 → 合并 |
| 16 | org | `--org-smoke` | `ORG_SMOKE create=ok`、`switch=ok`、`isolated=ok`、`visible=ok`、`personal-intact=ok`、`done` | 个人/单位空间隔离：项目/任务/日报/仓库/服务器/AI 记忆与会话互不可见（测试空间跑完删除） |

> 技能包、飞书确认卡、autopilot、local-exec 与 resume-batch 用例在 `--real-db` 下会**自动 SKIP**（会写库，不允许碰真实库）。
> `--module-preset` 在 `--real-db` 下会先读真实 `meta.modules_disabled` 原值，跑完用 `sqlite3` 精确恢复；读不到原值（库还没建立）时回退为“再应用一次全量版”，并在输出里打印核对结果。

### 4.4 在线用例（手动，需真实库与凭证）

`--online --real-db` 才可用，会读写真实库、产生网络请求/AI token：

| 用例 | 命令 | 前置条件 |
|---|---|---|
| git | `--smoke` | 内网 Gitea 可达、仓库已配置 |
| ai | `--ai-smoke` | AI key 已配置（**产生 token 费用**） |
| mail-ai | `--mail-ai-smoke` | AI key；会临时入库测试邮件后删除 |
| mail-sync | `--mail-sync-now` | 已配置 IMAP 账户；会写入真实邮件 |
| mail-resync | `--mail-resync` | 同上；会重置 UID 基准并重拉最近 200 封 |
| mail-net | `--mail-net-smoke` | 能连 QQ/163 的 993/465 端口（不需要授权码） |
| mail-proto | `--mail-proto-smoke` | 同上；用假授权码验证错误映射 |
| feishu | `--feishu-smoke` | 飞书 appId/secret；等 12s 收帧 |
| skill | `--skill-smoke` | 技能库里有可运行技能（可能调模型） |
| chief | `--chief-smoke` | AI key；**会真的创建任务**，谨慎 |
| sftp | `--sftp-smoke` | 已配置服务器 |

## 5. 报告

每次 `run-tests.sh` 结束都会生成：

* `tests/last-report.md`：人读版。用例表（状态/退出码/耗时/断言命中数）、失败详情（命令 + 失败原因 + 输出尾部 25 行）、跳过说明、环境信息；
* `tests/last-report.json`：机器读版。`summary`（pass/fail/skip）、`cases[]`（`name/args/command/status/exitCode/durationMs/assertionsHit/expect/reject/note/failureReason/outputTail`）。

失败时脚本仍会先写报告再以非 0 退出；原始单用例输出在 `tests/.cache/tmp/case-*.log`。

最近一次本机真实运行（macOS 26.6.2 arm64，v2.1.1 安装包 2026-11-01 20:06 构建）：

| 套件 | 命令 | 结果 | 耗时 |
|---|---|---|---|
| 类型检查 | `./typecheck.sh` | 61 个源文件通过（48 条 deprecation 警告，全部为存量） | 18.9s |
| 纯逻辑单测 | `./unit/run-unit-tests.sh --rebuild` | **通过 475 / 失败 0 / 跳过 0** | 编译（快照缓存）+ 运行 0.8s |
| 离线自检 | `./run-tests.sh --offline` | **通过 12 / 失败 0 / 跳过 0**（含 autopilot） | 4.58s |

## 6. CI（`.gitea/workflows/ci.yml`）

### 6.1 硬性限制：必须 macOS runner

本工程只能用 macOS 编译（SwiftUI / AppKit / PDFKit / Vision / WebKit / Security / UserNotifications 等系统框架）。**Linux runner 跑不了**，这不是依赖装不装的问题。

workflow 里 `runs-on: macos-latest`：

* GitHub 托管 runner 可直接用；
* **内网 Gitea 需要自建 macOS runner**（站点管理 → Actions → Runner，给 runner 打 `macos-latest` label）；
* **没有注册 macOS runner 时，这条 workflow 不会自动跑**（会一直排队，不会“自动通过”）。若自建 runner 的 label 不同，改 `runs-on` 即可。

### 6.2 CI 里做什么 / 不做什么

依次执行：

1. `RDWorkbench/tests/typecheck.sh` —— 全量 `swiftc -typecheck`（真门禁）；
2. `swiftc` 编译到 `$RUNNER_TEMP/rdworkbench-ci/`（复制 `build.sh` 的编译命令，**只产出裸可执行文件**，不组装 `.app`、不安装到 `/Applications`）；
3. `unit/run-unit-tests.sh` —— 纯逻辑单测；
4. `run-tests.sh --offline`（`WB_BIN` 指向上一步的临时二进制）—— 串行离线自检，用一次性数据库；
5. 上传 `last-report.md/json` 报告（`if: always()`；上传失败不影响测试结论）。

**不跑 `build.sh`**：它会安装到 `/Applications` 并重启应用，CI 机器上既不需要也不安全。

### 6.3 为什么 CI 里跑的是裸可执行文件

所有自检入口都在 `AppState.init()` 里分发并 `exit()`，不依赖 `.app` bundle 资源、不需要 `Info.plist`、不需要签名。裸二进制即可，CI 因此不必做 ad-hoc 签名/打包。

## 7. pre-commit 钩子

```bash
# 在仓库根执行
ln -sf ../../RDWorkbench/tests/pre-commit .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
```

提交前跑：`typecheck.sh` + `unit/run-unit-tests.sh`（约 25s + 首次 40s/之后 ~1s）。
临时跳过：`SKIP_PRECOMMIT=1 git commit ...`。

不放进 pre-commit 的：`run-tests.sh`（依赖已构建二进制；提交时机器上不一定有，且可能被运行中的应用占用）。

## 8. 常见问题

| 现象 | 原因 / 处理 |
|---|---|
| `✗ 检测到研发管理工作台正在运行` | 有实例在用同一个 SQLite 库。退出应用；或只跑离线套件时加 `--allow-running`（仍用一次性库）。 |
| 用例显示 `SKIP 当前二进制未包含该开关` | 仓库里的 `.build` 二进制是旧构建。重新构建（`swiftc` 到临时目录或本地 `build.sh`）后重跑；CI 不受影响。 |
| `--module-preset` 后侧栏模块数不对 | 脚本会恢复原 `meta.modules_disabled`；真实库模式请勿中断脚本。可手动 `sqlite3 ~/Library/Application\ Support/RDWorkbench/workbench.db "select value from meta where key='modules_disabled'"` 检查。 |
| 二进制路径不存在 | 先构建。CI 里由 workflow 编译到 `$RUNNER_TEMP` 并通过 `WB_BIN` 传入。 |
| 单测编译报 `input file ... was modified during the build` | 编译期间源码被其他进程改动；脚本已用源码快照规避，重跑即可。 |
| 单测 `SKIP seal→open 往返` | 说明没有用隔离 HOME 运行；请用 `./unit/run-unit-tests.sh`（它强制 `CFFIXED_USER_HOME`）。 |
