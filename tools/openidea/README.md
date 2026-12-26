# OpenIDEA Web Server（RDWorkbench `ide.open` 用）

本目录提供 **OpenIDEA v0.1.61（macOS arm64）Server** 的可复现安装脚本与接入说明。
它把官方 release 的 `openidea-server` 二进制和从源码 tag 构建的前端 `dist/` 准备到**构建缓存目录**；
`RDWorkbench/build.sh` 打包时会把它们复制进 `研发管理工作台.app/Contents/Resources/openidea/`。
RDWorkbench 客户端用内置的 WKWebView 打开这个 IDE —— **用户不需要单独安装 OpenIDEA，也不存在第二个软件**。
（不修改 OpenIDEA 源码；Apache-2.0 未修改二进制 + 同 tag 源码构建的前端。）

- 上游：<https://github.com/l0ng-ai/openidea>（Apache-2.0）
- 版本：`v0.1.61`，tag commit `2ecabf4af72cdefcf5dbc08b31f436fc262ad26e`（2026-12-17）
- 相关文档：`workbench-server/docs/code-workspace.md` §4.3（`ide.open`）、§6（接入点）

## 1. 构建期运行时（2026-12-18 已在本机装好并实测）

缓存目录（库外、不进 git；`build.sh` 从这里拷进 app 包）：

```
~/Library/Caches/RDWorkbench/openidea/runtime/            # 约 256 MB，构建期 staging
├── bin/openidea-server        # 218 MB（228,397,888 字节），release 二进制，SHA-256 已校验
├── web/dist/                  # 38 MB，1096 个文件（index.html、boot.js、assets/、splash.css…）
├── VERSION                    # 第一行是版本号；其余为 tag / commit / 校验和 / 构建信息
├── README.md                  # 本文件
├── LICENSE                    # Apache-2.0
└── NOTICE                     # 上游 NOTICE
```

其它位置（库外）：

- 下载与构建缓存：`~/Library/Caches/RDWorkbench/openidea/`（`downloads/`、`src/openidea/`（含 599 MB `node_modules`）、`build.log`）
- **app 内置位置**（`build.sh` 自动拷贝）：`研发管理工作台.app/Contents/Resources/openidea/{bin/openidea-server, web/dist, VERSION, LICENSE, NOTICE}`
- 可写状态（每项目 home / 日志）：`~/Library/Application Support/RDWorkbench/openidea-state/{server-home/<短哈希>, logs}`（由客户端创建并复用；不写进 app 包）

`VERSION` 样例：

```
0.1.61
tag=v0.1.61
source-commit=2ecabf4af72cdefcf5dbc08b31f436fc262ad26e
arch=macos-aarch64
server-asset=openidea-server-macos-aarch64.gz
server-sha256=8bf85a64051f3d0865de019e2407c0ec3a0d13ac14bc476ed5c962ca17c2e804
dist-origin=built from source tag v0.1.61 (commit 2ecabf4af72cdefcf5dbc08b31f436fc262ad26e)
dist-files=1096
dist-kb=38880
pnpm-version=12.30.1
node-version=v24.14.1
installed-at=2026-12-18T14:42:50Z
```

## 2. 安装 / 重装

```bash
bash tools/openidea/install-openidea.sh
```

- 幂等：同版本已装好时直接退出（< 0.1 s）；`--force` 才重装。重装走本地缓存时只重新校验/拷贝，不重新下载或构建。
- 选项：`--install-dir DIR`、`--cache-dir DIR`、`--dist-dir DIR`（用现成的 dist，跳过构建）、`--rebuild-dist`、`--force`、`--help`。
- 环境变量：`OPENIDEA_INSTALL_DIR`、`OPENIDEA_CACHE_DIR`、`OPENIDEA_DIST_DIR`。
- 依赖：macOS arm64、`curl`、`git`、`node/npx`（实测 node v24.14.1；脚本用 `npx pnpm@12.30.1` 锁定包管理器版本）。
- 脚本做什么：
  1. 下载 release 的 `openidea-server-macos-aarch64.gz` 与同名 `.sha256`，**校验 SHA-256**（脚本里硬编码固定值
     `8bf85a64…2e804`，并与 release `.sha256` 比对），解压到 `bin/openidea-server`。
  2. 取前端 `dist/`：release 的 `OpenIDEA_aarch64.app.tar.gz` 里只有 Tauri App（12 个条目，前端打包进了二进制），
     **没有独立的 `dist/`**；因此脚本浅克隆 `l0ng-ai/openidea` 的 `v0.1.61` tag，核对 commit 后
     `pnpm install --frozen-lockfile && pnpm build`，把 `dist/` 拷入 `web/dist/`。
     构建结果缓存在 `~/Library/Caches/RDWorkbench/openidea/src/openidea`，以 commit 为标记复用。
  3. 把 `bin/`、`web/`、`VERSION`、`README.md`、`LICENSE`、`NOTICE` 换入安装前缀（旧目录先备份后删除），并校验 `--version`。
- 耗时：本机首次冷构建端到端约 **8 分 32 秒**（clone + pnpm install + tsc + vite build）；再次 `--force` 走缓存约 7 秒。
- `pnpm install` 会提示 4 个包要求 Node `^24.15.0`（当前 24.14.1），**只是警告**，构建已通过；产物为 build 成功后的 `dist/`。

## 3. 启动（推荐参数）

```bash
BASE="/Applications/研发管理工作台.app/Contents/Resources/openidea"   # 随 app 内置
STATE="$HOME/Library/Application Support/RDWorkbench/openidea-state"  # 可写状态
PROJECT="$(git -C /Users/you/DEV/gongzuo rev-parse --show-toplevel)"
PORT=55432                                   # 选一个空闲端口
TOKEN="$(openssl rand -hex 16)"              # 每次启动随机；不要写进日志/提交
HOME_DIR="$STATE/server-home/test"

"$BASE/bin/openidea-server" --web \
  --host 127.0.0.1 --port "$PORT" \
  --project "$PROJECT" \
  --web-dir "$BASE/web/dist" \
  --token "$TOKEN" \
  --home "$HOME_DIR"
```

- 打印 `OpenIDEA Web IDE listening on http://127.0.0.1:PORT/` 和带 token 的 URL；
  打开 `http://127.0.0.1:PORT/?token=TOKEN` 即自动登录。`ide.open` 返回的 `url` 就是这个带 token 的地址。
- `--web-dir` 必须是 **`web/dist`**（里面直接有 `index.html`），不是 `web`。
- `--project` 默认**自动信任**（不要加 `--no-trust-project`，否则会停在信任确认，自动化场景会卡住）；
  信任记录落在 `<home>/data/project-trust.json`。`<home>` 不存在时 server 会自动创建 `config/` 与 `data/`。
- `--home` 用**每项目独立**目录、放在库外（推荐 `<base>/server-home/<hash>`）；不要放项目目录里，否则会被索引器当项目文件。
  不传 `--home` 时默认 `~/.openidea`，所有项目共用（不推荐多项目并行）。
- 每个 `(project, 端口)` 一个进程；同一项目复用已启动进程与 URL（`ide.open` 的语义）。
- 停止：`kill -TERM <pid>`，日志显示 `shutting down openidea-server web mode`，进程干净退出，端口释放（实测无残留进程/子进程）。
  不要用 `--no-auth`（除非在会鉴权的反代之后）；不要绑 `0.0.0.0` 暴露到局域网。
- `--help` 可见的其它参数：`--base-path`、`--no-auth`、`--no-trust-project`；环境变量 `OPENIDEA_HOST/PORT/WEB_DIR/WORKSPACE_DIR/SERVER_HOME/WEB_TOKEN`。

## 4. 实测结果（2026-12-18 22:43，端口 55432，project=/Users/you/DEV/gongzuo，空临时 home）

| 检查 | 结果 |
|---|---|
| `bin/openidea-server --version` | `openidea-server 0.1.61 (protocol 5)` |
| 启动到 `/api/health` 200 | **0.12 s**（冷启动、空 home）；复用 home 重启 0.113 s |
| `GET /api/health`（免鉴权） | `200`，`{"protocol":5,"status":"ok","version":"0.1.61"}`；本机 `time_total`=0.000472 s |
| `GET /` 不带 cookie | `401`，登录页（同样带 `X-Frame-Options: DENY`） |
| `GET /?token=TOKEN`（不跟随） | `302`，`Location: /`，`Set-Cookie: openidea_token=<token>; Path=/; Max-Age=2592000; HttpOnly; SameSite=Lax` |
| `GET /` 带该 cookie | `200`，`text/html; charset=utf-8`，7837 字节，`<html lang="en"…>` 的 OpenIDEA 页面 |
| `GET /boot.js` 带 cookie | `200`，10757 字节（静态资源同样要鉴权） |
| 重启后旧 cookie | `401`（服务端会话/令牌随进程重启失效，`ide.open` 重启进程后需返回新 `?token=` URL） |
| `kill -TERM` | 干净退出；`lsof :55432` 无监听、`pgrep openidea-server` 无残留；仓库内未产生 `.openidea` |

### 页面响应头（`GET /`，带 cookie）

```
content-security-policy: frame-ancestors 'none'; object-src 'none'; base-uri 'self'
x-frame-options: DENY
x-content-type-options: nosniff
referrer-policy: no-referrer
content-type: text/html; charset=utf-8
cache-control: no-cache
```

登录页（401）同样带 `X-Frame-Options: DENY` 与上述 CSP。源码位置：`crates/ide-host/src/web_server/mod.rs`
的 `page_headers()`（同时用于登录页与 `serve_index_html`），**没有关闭开关**。

### WebSocket（`/api/ws`，`Upgrade: websocket`，带有效 cookie）

| 请求的 `Origin` / 额外头 | 结果 |
|---|---|
| `https://api.workbench.example.com`（Host 为 `127.0.0.1:55432`） | **403** `{"error":"cross-origin rejected"}` |
| `null` | 403 |
| 无 Origin（CLI/测试） | 101 Switching Protocols |
| `http://127.0.0.1:55432`（同源） | 101 |
| `https://api.workbench.example.com` + `X-Forwarded-Host: api.workbench.example.com` | 101（反代同源场景） |
| 无 Origin 且无 cookie | 401 |

源码：`crates/ide-host/src/web_server/mod.rs` 的 `is_same_origin()` / `handle_http()`（`/api/ws` 分支）：
有 `Origin` 时必须与 `Host` 或 `X-Forwarded-Host`（去掉默认端口后）一致，`null`/空视为跨源；无 `Origin` 放行。
**Origin 不会因为带着合法 token 而放宽**。日志有 `WARN … rejected cross-origin WebSocket upgrade`。

## 5. 能否在 `https://api.workbench.example.com` 的工作台页面里 iframe 内嵌 `http://127.0.0.1:PORT`？

**不能。** 三层独立原因，前一层已足够否决：

1. **框架头（决定性）**：`/` 与登录页都返回 `X-Frame-Options: DENY` 和
   `Content-Security-Policy: frame-ancestors 'none'`，任何父页面（包括 `https://api.workbench.example.com`）都无法把它放进 iframe，
   浏览器直接拒绝渲染；没有配置项可关（要改只能改上游代码或由反代重写响应头）。
2. **WebSocket Origin**：即使去掉框架头，iframe 里的页面发 `/api/ws` 会带 `Origin: https://api.workbench.example.com`，
   而 `Host` 是 `127.0.0.1:PORT`，`is_same_origin` 判为跨源 → **403**（上表已实测）。
3. **Cookie（SameSite / 三方）**：`openidea_token` 是 `HttpOnly; SameSite=Lax`，跨站 iframe 子请求不会携带；
   且浏览器对第三方 Cookie 的限制因浏览器而异（Safari/Firefox 默认拦截），在跨站 iframe 内登录不可靠。
   混合内容方面，Chromium/Firefox 把 `http://127.0.0.1` 视作 potentially trustworthy（通常不算混合内容拦截），但这不是放行条件——
   上面的框架头与 WS Origin 已把路堵死。

**推荐做法**：用新标签页/新窗口打开 `http://127.0.0.1:PORT/?token=TOKEN`（顶层导航，Cookie 正常生效，
`127.0.0.1` 是安全上下文）。工作台「代码」页的「打开 OpenIDEA」用 `window.open` / `<a target="_blank">`，不要用 iframe。
若一定要同源 iframe，需要在 `https://api.workbench.example.com` 下做同源反代（转发 `Host`/`X-Forwarded-Host`、`--base-path`）
并重写掉 `X-Frame-Options`/CSP——这等于绕过上游的点击劫持防护，**不建议，也未实施**。

## 6. 已知坑

- **不要用桌面包取 dist**：`OpenIDEA_aarch64.app.tar.gz` 里只有 `OpenIDEA.app`（12 个条目），前端不在文件系统里；
  `dist/` 只能构建（本脚本）或从别处取得后用 `--dist-dir` 传入。
- **首次构建要几分钟且要联网**（GitHub + npm registry）；`node_modules` 约 600 MB 在缓存目录，不在仓库、不在安装前缀。
- **签名**：二进制是 ad-hoc/linker-signed（`codesign -dv` 显示 `Signature=adhoc`），未 notarize；用 curl 下载不带
  quarantine 属性，终端直接可执行。若用浏览器手工下载，先 `xattr -dr com.apple.quarantine <文件>`，否则 Gatekeeper 可能拦。
  脚本里已对二进制做一次 `xattr -d com.apple.quarantine`（无属性时忽略）。
- **自动信任**：`--project` 默认自动信任并写入 `<home>/data/project-trust.json`；加 `--no-trust-project` 会需要页面确认，别加。
- **端口与 token**：每个 `(project, port)` 起一个进程；token 随机、重启后旧 cookie 失效（401），`ide.open` 必须用新 URL。
  带 token 的 URL 不要打日志/上报。
- **只看 `/api/health` 200 就该可用**，实测 0.12 s 达到；启动后 stdout 两行提示（监听到哪、带 token URL）。
- **`--web-dir` 指到 `web` 而不是 `web/dist`** 会 404 `index.html not found`。
- **首页只认 `index.html`**；`dist/` 全部静态资源（含 `boot.js`、`assets/*`）都要 cookie，未鉴权一律 401 登录页。
- **缓存/清理**：`~/Library/Caches/RDWorkbench/openidea` 可整个删掉（下次会重新下载/构建）；`build.log` 是最近一次构建日志。
- **不要提交安装产物**：`bin/`（218 MB）、`web/dist/`（38 MB）、缓存都不在仓库；仓库里只有 `tools/openidea/` 下两个小文件。

## 7. 卸载 / 升级

```bash
# 先停掉所有 openidea-server（kill -TERM <pid>）
rm -rf "/Applications/研发管理工作台.app"                                   # 运行时在 app 内，随 app 一起删
rm -rf "$HOME/Library/Caches/RDWorkbench/openidea"                        # 下载与源码构建缓存（可选）
rm -rf "$HOME/Library/Application Support/RDWorkbench/openidea-state"     # 各项目 home / 日志（可选）
```

升级（新版本仍须是 macOS arm64，且确认 release 有同名 server 资产）：

1. 核对新 tag 的 commit、`openidea-server-macos-aarch64.gz.sha256` 值，改脚本顶部 4 个常量：
   `OPENIDEA_VERSION`、`OPENIDEA_TAG`、`OPENIDEA_SOURCE_COMMIT`、`OPENIDEA_SERVER_SHA256`。
2. `bash tools/openidea/install-openidea.sh --force`（新 commit 会自动重新 clone/构建 dist；旧 `home` 目录保留）。
3. 若升级跨协议不兼容，清掉 `server-home/<hash>` 里的缓存或全部 home 再启动（会重新索引）。
4. 只想换前端 dist：`bash tools/openidea/install-openidea.sh --force --dist-dir /path/to/dist`。

回滚：删除安装前缀后按旧常量重跑脚本即可；`VERSION` 里有当前版本的 commit 与校验和留档。

## 8. 来源与许可

- 上游仓库：<https://github.com/l0ng-ai/openidea>，授权 **Apache License 2.0**（`LICENSE`、`NOTICE` 已随安装复制到安装前缀）。
- Server：`https://github.com/l0ng-ai/openidea/releases/download/v0.1.61/openidea-server-macos-aarch64.gz`
  （69,179,009 字节；SHA-256 `8bf85a64051f3d0865de019e2407c0ec3a0d13ac14bc476ed5c962ca17c2e804`，
  与同 tag 的 `.sha256` 一致，已校验）。
- 前端：源码 tag `v0.1.61` = commit `2ecabf4af72cdefcf5dbc08b31f436fc262ad26e`，`pnpm build` 原样产出（未改源码），
  依赖按仓库 `pnpm-lock.yaml`（`--frozen-lockfile`）安装。
- 本仓库不复制 OpenIDEA 源码，也不修改二进制；仅按 Apache-2.0 要求在安装前缀保留 `LICENSE`/`NOTICE`。
