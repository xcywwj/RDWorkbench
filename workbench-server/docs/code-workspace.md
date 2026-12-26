# 代码工作区：服务端配置 + 本地执行器 + OpenIDEA

> 2026-12-18 ｜ 状态：**已实现**（V26 / 工作台「代码」页 / macOS DeviceExecutor / 内嵌 OpenIDEA；2026-12-18 真机 E2E 验证）

## 1. 结论

服务端**碰不到本地 Git**。所以 Git 与编译的边界是：

| 层 | 放哪 | 内容 |
|---|---|---|
| 仓库配置、目录档案、同步/编译结果 | **服务端**（PG，V26） | 名称、仓库地址、分支、设备 id、本地目录、构建命令、最近状态/提交/构建输出 |
| git 命令、目录探测、编译、拉起 IDE | **本机 macOS 客户端**（DeviceExecutor） | `/usr/bin/git`、`/bin/zsh -lc`、`openidea-server --web` |
| 展示与操作 | 工作台网页 + macOS | 列表、同步、编译、打开 IDE |

流程：工作台点「同步」→ 服务端写 `device_jobs` 并通过 `/ws/device` 下发 `tool.invoke` → 本机执行 → `tool.result` 回传 → 服务端解析结果写入 `code_repo`。

**换目录**：同步/刷新时本机发现目录不存在 → 结果 `status=missing` → 工作台提示「本地目录不存在」→ 用户「添加新目录」→ `POST /dirs` 新增目录绑定（旧的置为历史）→ 再点同步。

## 2. 数据表（Flyway V26）

`code_repo`

| 列 | 说明 |
|---|---|
| id / org_id / project_id | 归属；project_id 可空 |
| name / repo_url / default_branch | git 配置 |
| device_id / local_path | 本地目录设置（哪台设备的哪个目录） |
| build_cmd | 编译命令（白名单内的本地确认命令） |
| status | unknown / ok / missing / error（路径状态） |
| branch / head_sha / head_subject / dirty_count / ahead / behind | 最近一次同步快照 |
| last_sync_at / last_sync_message | 同步结果 |
| last_build_at / last_build_ok / last_build_message / last_build_output | 最近构建结果 |
| ide_url / ide_updated_at | 最近一次 `ide.open` 返回的 OpenIDEA Web URL |
| version / created_by / created_at / updated_at | 乐观锁与审计 |

`code_repo_dir`：`id, org_id, repo_id, device_id, path, active, added_at, retired_at`。
同一仓库只有一条 `active=true` 的目录；新增目录时旧的置 `active=false` 并写 `retired_at`。

## 3. REST API（全部要求登录，按 org 隔离）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/v1/code/repos?projectId=` | 仓库列表（含状态），按 updated_at desc |
| GET | `/api/v1/code/repos/{id}` | 详情 |
| POST | `/api/v1/code/repos` | 新建配置，body：`{name, projectId?, repoUrl, defaultBranch, deviceId, localPath, buildCmd}` |
| PATCH | `/api/v1/code/repos/{id}` | 改名/地址/分支/构建命令/项目归属，必须带 `version` |
| DELETE | `/api/v1/code/repos/{id}` | 删除配置（不动本地文件） |
| POST | `/api/v1/code/repos/{id}/sync` | 下发 `code.git` op=sync，返回 `{jobId, repo}` |
| POST | `/api/v1/code/repos/{id}/build` | 下发 `code.build`，返回 `{jobId, repo}`；buildCmd 为空 → 400 |
| POST | `/api/v1/code/repos/{id}/dirs` | 添加新目录并设为活动目录，body：`{deviceId, localPath}`，返回 repo（status=unknown，需再同步） |
| POST | `/api/v1/code/repos/{id}/ide` | 下发 `ide.open`，返回 `{jobId, repo}` |
| GET | `/api/v1/devices/jobs/{jobId}` | 复用设备任务查询（轮询结果） |

`CodeRepoVO`：上表字段 + `dirHistory: [{path, deviceId, active, addedAt, retiredAt}]`。

## 4. 设备工具协议（`/ws/device`）

`tool.invoke` 的 `arguments` 为 JSON **字符串**。

### 4.1 `code.git`（op = status | sync）

请求 `{"repoId":1,"path":"/Users/.../project","op":"sync"}`。
约束：`path` 必须是本机确认过的目录，且 `git rev-parse --show-toplevel` 与 path 一致。

结果 `output`（JSON 字符串）：

```json
{"status":"ok","branch":"main","headSha":"...","headSubject":"...","dirtyCount":0,
 "ahead":0,"behind":0,"message":"已同步（快进 3 个提交）"}
```

目录不存在：`{"status":"missing","message":"本地目录不存在：/path"}`，`ok=false`。
其他失败：`{"status":"error","message":"<git stderr 前 1KB>"}`，`ok=false`。

`op=sync` 行为：目录存在 → `git fetch --all --prune` → 若追踪上游且 behind>0 → `git pull --ff-only`；有本地改动或分叉只 fetch + 报告，不强制合并。最后总是回传 status 快照。

### 4.2 `code.build`

请求 `{"repoId":1,"path":"/path","cmd":"npm run build","timeoutSec":600}`。
约束：本机只执行「本机已确认过」的 (path, cmd) 组合；首次需要用户在本机 macOS 上确认（NSAlert），拒绝则不执行。结果：

```json
{"status":"ok","exitCode":0,"message":"编译成功","output":"<结尾 8000 字日志>"}
```

### 4.3 `ide.open`

请求 `{"repoId":1,"path":"/path"}`。
本机找到 openidea-server（见 `tools/openidea/` 安装脚本），必要时在空闲端口启动：
`openidea-server --web --host 127.0.0.1 --port <port> --project <path> --web-dir <dist> --token <随机> --home <dir>`，
健康检查 `/api/health` 通过后返回：

```json
{"status":"ok","url":"http://127.0.0.1:PORT/?token=TOKEN","port":PORT,"message":"OpenIDEA 已启动"}
```

已经为该 path 启动过 → 直接返回同一个 URL。失败（未安装等）→ `{"status":"error","message":"..."}`，`ok=false`。

## 5. 本机安全约束（macOS DeviceExecutor）

- 只接受服务端白名单工具：`echo/uptime/code.git/code.build/ide.open`。
- 目录白名单：首次遇到某路径，NSAlert 让用户确认「允许工作台访问目录 X」，确认写入本机
  `~/Library/Application Support/RDWorkbench/code-allowlist.json`（`{dirs:[], builds:{path:[cmd]}}`）；
  未确认直接拒绝。自动化验收可用环境变量 `RDWB_CODE_AUTO_APPROVE=1`（仅测试时使用，用完重启恢复）。
- 构建命令白名单：`(path, cmd)` 首次执行需用户确认；确认后缓存。服务端改 cmd 后需重新确认。
- `path` 一律 realpath 规范化；`code.git` 再要求 `git rev-parse --show-toplevel` 等于该路径；
  相对路径、`..`、非仓库、子目录一律拒绝。
- 所有命令 `GIT_TERMINAL_PROMPT=0`，不允许交互式输入。
- **deviceId 必须持久**：`UserDefaults` 的 `deviceExecutor.deviceId`（首次生成，之后复用；可用 `RDWB_DEVICE_ID`
  覆盖便于测试）。否则重启后 code_repo 里存的 deviceId 找不到设备。
- 构建在独立进程组里跑（超时先 SIGTERM 3s 再 SIGKILL 组），输出取末尾 8000 字符并保证 JSON ≤12000。
- `ide.open` 用系统 `Process` 启动 openidea-server；同路径复用同一 URL；退出/登出时终止自己拉起的进程。

## 6. OpenIDEA 接入点（源码结论）

- `l0ng-ai/openidea`（Apache-2.0，Rust + Tauri，v0.1.61，2026-12-17）。
- Web 服务器模式：`openidea-server --web`，同一个端口提供前端静态资源 + HTTP API + `/api/ws` WebSocket；
  参数：`--host --port --web-dir --project --home --token`，`/api/health` 免鉴权；见 `docs/en/guide/web-server.mdx`。
  实测：`/?token=` → 302 并种 `openidea_token` HttpOnly SameSite=Lax cookie；无 cookie 401。
- 桌面 App 也可在 Settings › Tools › Web Server 启停同一服务（桌面 App 内置前端，release 的 server 只有二进制，
  `web/dist` 由 `tools/openidea/install-openidea.sh` 从同一 tag 源码构建）。
- 本机 CLI `openidea <path>` 是把目录交给已运行的 OpenIDEA 桌面端。
- 我们不复制其源码；以独立进程方式集成（Apache-2.0 未修改二进制），通过 URL 打开。

**内嵌 iframe 不可行**：响应头 `X-Frame-Options: DENY` + `CSP frame-ancestors 'none'`；即便去头，
`/api/ws` 会校验 Origin（`https://api.workbench.example.com` → 403），且 SameSite=Lax cookie 在跨站 iframe 不发。
所以「打开 OpenIDEA」永远是**新标签页**打开 `http://127.0.0.1:<port>/?token=…`。

工作台「代码」页：仓库列表 → 同步 / 编译 / 打开 OpenIDEA（新标签）；`status=missing` 时提示添加新目录 → 再同步。

## 7. 落地清单与验证（2026-12-18）

| 层 | 文件 |
|---|---|
| 迁移 | `workbench-server/src/main/resources/db/migration/V26__code_workspace.sql` |
| 服务端 | `workbench-server/src/main/java/cloud/xcy/workbench/code/**`；`device/service/DeviceService.java`（白名单 + 事件）、`DeviceJobCompleted.java` |
| 单测 | `workbench-server/src/test/java/cloud/xcy/workbench/code/service/CodeRepoServiceTest.java`（11 条；总计 40 条全过） |
| 网页 | `workbench-server/src/main/resources/static/{index.html,app.js,style.css}`（「代码」页，`/#code` 深链） |
| macOS | `RDWorkbench/Sources/App/Remote/DeviceExecutor.swift`、`DeviceCodeTools.swift`；`UI/Features/Git/GitReviewView.swift` 加「代码工作台（在线）」入口 |
| OpenIDEA 运行时 | 准备脚本 `tools/openidea/install-openidea.sh`、说明 `tools/openidea/README.md`；构建期存 `~/Library/Caches/RDWorkbench/openidea/runtime/`，`build.sh` 打进 `研发管理工作台.app/Contents/Resources/openidea/`（随 app 走，不单独安装）；可写状态 `~/Library/Application Support/RDWorkbench/openidea-state/` |

验证：
1. `mvn test` 40/40；`./deploy.sh` 发布到 `api.workbench.example.com`，Flyway V26 已应用，health UP。
2. 假设备 WebSocket E2E（模拟本机执行器）：同步缺目录 → `status=missing` → 添加新目录 → 再同步成功 →
   构建 → 打开 IDE → PATCH 乐观锁（旧 version 40900）→ 删除，全部通过。
3. 真实 macOS App E2E：测试仓库 `/tmp/rdwb-e2e-repo`（有未提交改动）：
   - 同步：`status=ok`、`branch=main`、40 位 headSha、`dirtyCount=1`、`headSubject=init: e2e demo`；
   - 编译 `echo REAL_BUILD_OK`：`lastBuildOk=true`，输出入库；
   - 打开 IDE：返回 `http://127.0.0.1:65189/?token=…`，`/api/health` = `{"protocol":5,"status":"ok","version":"0.1.61"}`；
   - 移动目录后同步：`status=missing` → `POST /dirs` 新目录 → 同步成功 → 编译成功（在新目录）；
   - 验证完毕已删除测试仓库/目录/测试账号与设备任务，清理 allowlist，App 已恢复普通启动。
4. 网页「代码」页：headless Chrome + mock API 37/37 断言通过（新建/编辑清空项目/同步/编译/IDE 轮询/
   missing→dirs→auto sync/删除/`#code` 深链）。

已知限制：
- 内嵌 iframe 不可行（见 §6）；OpenIDEA 只能新标签页打开。
- 首次访问目录/首次构建会弹 macOS NSAlert 本机确认；真实点击未自动化验证（自动化走 `RDWB_CODE_AUTO_APPROVE=1`）。
- App 被 `kill -9`/崩溃时，它拉起的 openidea-server 可能成为孤儿进程（正常 Cmd+Q / 登出会清理）。
- **macOS 客户端「代码」模块（2026-12-18 晚）**：原「Git 审阅」与代码工作区合并为单一侧栏模块「代码」（`.git` 用例改名、标题「代码」）。
  - 仓库列表读服务端 `code_repo`（首次进入把本地 SQLite repos 里有 local_path 的旧仓库自动迁到服务端一次，记 `meta.code.migratedLocalRepos=1`）。
  - 右侧两个页签：`Git 审阅`（沿用 LocalGitPane：状态 / 改动 / 分支 / 提交 / 推送）+ `构建 · OpenIDEA`（同步快照、编译命令、构建输出）。
  - 「打开 OpenIDEA」在 app 内用 WKWebView 内嵌打开（`OpenIDEAEmbeddedView`）：顶层导航不受 XFO 限制；同源 Origin 通过 WS 校验；cookie 正常。不再跳到外部浏览器。
  - **一个软件**：`openidea-server` + `web/dist` 作为 `研发管理工作台.app/Contents/Resources/openidea/` 内置；不安装 / 不包含独立 OpenIDEA.app。
    运行时解析顺序：`RDWB_OPENIDEA_DIR` → app bundle → 旧 Application Support（兼容）；可写状态（server-home/logs）固定到 `openidea-state/`。
  - 客户端新增文件：`Model/CodeWorkspaceModels.swift`、`Remote/RemoteAPI+Code.swift`、`UI/Features/Code/{CodeWorkspaceView,CodeRepoForm,OpenIDEAEmbeddedView}.swift`；`Navigation` / `ShellView` / `ModulePrefs` 接入。
  - 已真实 UI 验证：迁出 2 个仓库（工作站 / 淘贝网）；Git 审阅显示改动/提交/分支；「打开 OpenIDEA」内嵌 IDE 加载 gongzuo 工程成功；「编译」经本机 NSAlert 确认后 mvn compile 成功。
  - `同步` 在 2026-12-18 晚对工作站失败：`git fetch` 报 Gitea 10.0.0.66:3605 不可达 / `~/.git-credentials.lock` 陈旧锁。代码路径已由假设备 /tmp 仓库 E2E 验证。
- 鸿蒙端未接入代码页。
