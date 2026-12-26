# 服务端安全审计与加固报告

> **2026-12-19 注**：本报告写于 10.0.0.77 上线前。2026-12-18 服务已迁云到 `203.0.113.10`
> （域名 `api.workbench.example.com`），部署侧加固（UFW / sshd / fail2ban / Nginx、仅监听 loopback）已在云上复做；
> 应用层修复结论继续有效，文中涉及的主机地址为当时地址。

- 日期：2026-12-06
- 范围：`workbench-server/`（Spring Boot 3.5.7 + Sa-Token + MyBatis-Plus + PostgreSQL/Redis + WebSocket）
- 方法：4 组并行只读代码审计（访问控制/注入与文件/密钥与部署/Agent 与 WebSocket）+ 主线复核 + 对 10.0.0.77 的只读环境核查
- 结论：**发现并修复 4 个可跨组织利用的高危越权、1 个跨租户会话读取、1 组 SSRF/密钥外带路径、3 处默认凭据问题**；上线前仍需完成 5 项部署侧动作（见第 4 节）。

---

## 1. 严重问题（已修复）

| # | 问题 | 证据（修复前） | 影响 | 修复 |
|---|---|---|---|---|
| C1 | **任意登录用户可用他人组织邮箱发信** | `MailSender.send` 调 `MailAccountService.requireById`，该方法只 `selectById`，无 orgId 条件 | 枚举 `accountId` 即可用企业真实邮箱发钓鱼/垃圾邮件，并把副本写进受害者"已发送" | `MailAccountService.requireInOrg(id, orgId)`；`send/sync` 全部改为按当前组织取 |
| C2 | **`/agent/context` 可读任意会话历史** | `AgentService.context` 未调用 `requireSession`，`loadHistory` 只按 `sessionId` 查 | 遍历自增 `sessionId` 读他人/他组织 AI 对话、邮件问答、知识库片段 | `context()` 先 `requireSession`；`loadHistory` 增加 `org_id` 条件 |
| C3 | **设备通道可抢占他人设备、伪造任务结果** | `DeviceService.register` 只按 `deviceId` 查并改写 `org_id`；`registry.register` 直接覆盖；`completeJob` 不校验 job 归属 | 顶掉他人执行器连接、改写设备归属、伪造任意 job 结果（jobId 自增可枚举） | 设备绑定 `owner_user_id`、组织一经写入不可变、跨账号注册拒绝；`tool.result` 必须已注册且按 `device_id + pending` 条件更新；注册表拒绝跨账号覆盖 |
| C4 | **邮件草稿/发件箱跨组织读改删** | `MailComposeService.saveDraft/deleteDraft/saveOutbox` 只 `selectById/deleteById` | 传 `{}` 即回显他人草稿全文，可改写/删除 | 统一 `requireDraft/requireOutbox` 校验 orgId；删除改为带 org 条件的 delete |
| H1 | 简历岗位可跨组织删除 | `ResumeService.deleteJob` 直接 `deleteById` | 批量删空他人招聘岗位 | 删除前校验 `orgId` |
| H2 | 技能可跨组织读改删 | `SkillService.save(id)/delete/incUse` 无 org 校验 | 回显他人技能步骤/模板，可篡改删除 | 统一 `require(id)` + 带 org 条件删除 |
| H3 | AI `baseUrl` 可被普通成员改写 → SSRF + API Key 外带 | `AiConfigService.save` 无校验；`ChatModelClient` 带 `Authorization: Bearer <key>` 请求该地址 | 把组织已存 Key 发到攻击者域名；或打内网/云元数据；上游错误体经 SSE 回显 | `baseUrl` 仅允许 https + 公网地址；改地址必须重填 Key；写接口要求管理员；上游错误只回通用文案 |
| H4 | 审计日志无组织维度，管理员可跨租户翻阅 | `audit_log` 无 `org_id`，`AuditLogService.page` 不按 org 过滤 | OWNER/ADMIN 可看所有组织的操作明细（含汇报/沟通入参） | V16 增加 `org_id` 并在写入/查询两侧落地 |
| H5 | 默认口令与默认加密密钥 | `application.yml` 内置 DB/Redis 口令、`admin123`、`workbench-dev-secret-change-me` | 新部署直接可用公开口令；拿到 DB 备份即可解密邮箱凭据 | 移除默认值并 fail-fast；管理员密码留空则生成一次性随机密码；`WB_SECRET_KEY` 必填；密文升级为 `enc:v2:<kid>` 并支持历史 `v1` 解密 |
| H6 | 单请求可打爆内存/连接池 | 20MB 文本上传 → 逐片同步 embedding；JSON 体无上限；bulk 无条数限制 | 3.3G 内存机器可被单个请求拖垮 | 单文档 5MB/2000 片上限、仅前 200 片同步 embedding；JSON 请求体 8MB 上限；邮件 `syncLimit` 收敛到 1–100 |

补充修复：

- 任务/知识库的 `projectId` 外键校验必须属于当前组织（防止跨租户脏关联）。
- 设备下发工具改为**服务端白名单**（`echo`/`uptime`），不再依赖客户端自觉；客户端当前也只实现这两个。
- AI 对话改为独立有界线程池 + 单用户在途 2 个上限，避免刷接口挤占公共池。

---

## 2. 加固项（已实现）

| 项 | 变更 |
|---|---|
| 登录防爆破 | 三维度计数：`IP+账号`（5 次/15 分钟）、`IP`（30 次/10 分钟）、`账号`（50 次/15 分钟兜底）；**不存在的账号也计数**，消除"是否被锁"的用户名枚举；失败文案统一 |
| 账号锁定 DoS | 主锁定维度是 `IP+账号`，攻击者无法用 5 次错密码把别人的账号对所有人锁死；锁定判定与密码错误返回同一错误码 |
| 客户端 IP | 只有来自回环/内网（可信代理）时才采信 `X-Forwarded-For`，公网伪造无效 |
| Token 生命周期 | 默认 30 天 → **7 天**，并启用 `active-timeout` 7 天（`WB_TOKEN_TTL` 可调） |
| 响应头 | 统一 `X-Content-Type-Options`、`X-Frame-Options: DENY`、`Referrer-Policy`、CSP、Permissions-Policy；HTTPS 下加 HSTS |
| 接口文档 | springdoc 默认关闭（`WB_API_DOCS_ENABLED=false`），同时规避其无界缓存类 DoS |
| 健康检查 | `management.endpoint.health.show-details: never` |
| 请求体 | JSON ≤ 8MB；Tomcat 表单/吞掉上限收紧；WebSocket 单帧 16KB、空闲 120s |
| 错误信息 | 邮件/飞书/Agent SSE/工具有关异常不再把上游原文回显；只留 requestId 与通用文案，详情进日志 |
| AI 额度 | 新增每组织每日 token 上限（`WB_AI_DAILY_TOKEN_LIMIT`，0=不限），超限直接拒绝对话 |
| 发布脚本 | 上传目录 700、SHA256 校验后再安装、jar 权限 600、发布前预检 `WB_DB_PASSWORD/WB_SECRET_KEY` 存在、默认跑测试 |
| WebSocket | 允许来源可配（`WB_WS_ORIGINS`）、心跳 90s 超时清理、同设备只保留一条连接 |

---

## 3. 变更文件

- 迁移：`src/main/resources/db/migration/V16__security_tenant_hardening.sql`
- 设备：`device/{controller,service,ws,domain}`、`DeviceService`、`DeviceRegistry`、`DeviceWebSocketHandler`、`DeviceWebSocketConfig`
- 邮件：`MailController`、`MailSender`、`MailAccountService`、`MailComposeService`、`MailReceiver`、`SendMailCmd`
- Agent：`AgentService`、`ConfirmationService`、`AgentConfirmation`、`ToolRegistry`、`AiQuotaService`、`AiRunMapper`、`AgentExecutorConfig`
- 审计：`AuditLog`、`AuditLogMapper`、`AuditLogService`、`AuditAspect`
- 鉴权与配置：`AuthService`、`IpUtils`、`OrgGuard`、`UrlSafety`、`SecurityHeadersFilter`、`RequestBodyLimitFilter`、`CryptoService`、`AdminInitializer`、`application.yml`、`lombok.config`
- 业务：`TaskService`、`KbDocumentService`、`ResumeService`、`SkillService`、`AiConfigService`、`AiConfigController`、`ScheduleController`
- 工程：`deploy.sh`、`README.md`、新增测试 3 个（`DeviceServiceTest`、`UrlSafetyTest`、`IpUtilsTest`）

验证：`mvn test` 通过，**22 个用例全绿**（原 11 + 新增 11）。

---

## 4. 部署侧状态（2026-12-06 已执行）

已在 10.0.0.77 完成：

- 发布加固版（Flyway 自动执行 V16：设备归属、审计组织维度、确认卡发起人）；
- 首次全量备份并落地每日备份：`/usr/local/bin/workbench-backup.sh` + `/etc/cron.d/workbench-backup`（每天 03:15，`pg_dump` 自定义格式 + `kb-files` 打包，保留 14 天，日志 `backups/backup.log`）；
- 服务器安装 PostgreSQL 18 客户端（`/usr/pgsql-18/bin/pg_dump`），解决 15 客户端无法备份 18.7 服务端的问题；
- **默认管理员口令已轮换**（原 `admin123` 已确认可用，已改为随机强密码并验证旧口令失效）；
- 部署产物权限 600、发布走 SHA256 校验、上传目录 700；
- Tomcat 由 Boot 默认 10.1.48 覆盖到 10.1.55（同分支补丁）；
- `/doc.html`、`/v3/api-docs`、`/swagger-ui/**` 统一 404，未知路径返回 `40400`；
- 冒烟：登录、项目/任务/知识库/设备/日程/审计/成员/技能/招聘、邮件 IMAP 同步（验证凭据解密正常）全部 `code=0`，启动无异常。

### 尚未做（按用户决定推迟）

- **HTTPS**：局域网内暂用 HTTP，等公网发布前再做反代与证书。

### 核查记录：公网入口仍为 HTTP（按用户决定，局域网阶段暂不处理）

当时状态：

- `ss -lntp`：Java 监听 `*:8080`（所有网卡），firewalld 放行 `8080/tcp`；
- `nginx` 服务 **inactive**，配置里只有 80 端口 server 块，443 全被注释，`/etc/letsencrypt` 不存在。

后果：登录口令、Bearer token、邮件正文、AI Key 调用全部明文过网。局域网内可接受，公网发布前必须处理。

处理（待做）：

1. 用 Caddy 或 Nginx 起 HTTPS 反代（证书用域名或自签 + 内网信任），`proxy_pass http://127.0.0.1:8080`；
2. `application.yml` 加 `server.address: 127.0.0.1`（或 firewalld 只放行 443，关闭 8080 公网）；
3. 客户端与文档里的 `http://10.0.0.77:8080` 统一改 `https://`；
4. 若要公网直连，至少先做端口收敛 + 反代，不能裸奔 8080。

> 局域网阶段保留 8080 直连；上公网前必须完成上面 4 步。

### 已执行 · V16 迁移

V16 新增 `devices.owner_user_id`、`audit_log.org_id`、`agent_confirmations.user_id`，并把历史确认卡按会话回填 user_id（实测 8 条全部回填）。已应用成功，schema 版本 16。**回滚只能回代码，不能回这条迁移**。

### P1 · 密钥与口令

- `WB_SECRET_KEY` 已确认在服务器 env 中设置（`SECRET_KEY=set`），保持不要更换；
- 历史上若曾用默认密钥加密，`WB_SECRET_KEY_LEGACY` 保留默认值即可解密，重新保存一次凭据后会写成 `enc:v2`；迁移完成后把该变量置空；
- `WB_DB_PASSWORD`/`WB_REDIS_PASSWORD` 已在 env 中设置（`DB_PASS=set`）；确认 DB/Redis 只对 10.0.0.77 放行，且两者口令不同；
- 管理员口令已于 2026-12-06 轮换为随机强密码；各客户端需用新口令重新登录一次。

### 已落地 · 备份与恢复

- `/usr/local/bin/workbench-backup.sh`：每天 03:15 由 `/etc/cron.d/workbench-backup` 触发，`pg_dump -F c` + `kb-files` 打包，保留 14 天，日志 `backups/backup.log`；
- 首次备份已验证（数据库 3.6MB、kb-files 23KB），备份目录 700；
- **仍建议**：每周把 `backups/` 同步一份到另一台机器（当前与业务同盘，磁盘损坏会一起丢）；每季度做一次恢复演练（`pg_restore` 到临时库并启动一次）。

### P2 · 依赖

- springdoc 2.8.9 已在生产关闭，风险面收敛；后续升级到 2.9.x 再考虑重新开启（仅内网）；
- Spring Boot 3.5.x 建议跟进补丁版本；升级前在测试环境跑一遍 22 个用例与登录/发信/设备三条链路；
- Tomcat 已覆盖到 10.1.55（同分支补丁）；PostgreSQL JDBC 仍为 Boot 管理的 42.7.8，本项目未使用 `byte[]`/大对象绑定，相关注入公告的可达路径有限，升级前需在测试环境验证。

---

## 5. 面向"共有 OA 平台"的缺口（按优先级）

当前代码是"单管理员、多工作空间"的形态，开放给多用户前还缺这些能力：

1. **注册与用户生命周期**：现在没有注册接口，只有空库初始化的管理员。需要邀请制/审核制开户、禁用/删除、密码找回、邮箱或短信验证。
2. **按组织的角色**：`sys_user_org.role` 已写入但**从未被读取**；目前权限判断用的是全局 `sys_user_role`。需要把 `OWNER/ADMIN/MEMBER` 落到"当前组织"维度，否则 A 组织的管理员在 B 组织也生效。
3. **AI 余额与充值**：本轮只加了"每组织每日 token 上限"。真正的充值体系需要：账户余额表、充值订单、消费流水（`ai_runs` 已有 prompt/completion token，可做计费依据）、套餐与限速、对账与退款。
4. **多租户兜底**：目前隔离靠每个 service 自觉写 `eq(orgId)`。建议引入 MyBatis-Plus `TenantLineInnerInterceptor`（按当前 org 自动加条件），把"漏写一处就变 IDOR"的风险从流程问题降为框架保证。
5. **限流网关**：登录已有双维度限流，但注册、发信、上传、AI 对话仍只有单机内存/线程池限制。多实例后需要 Redis 令牌桶或网关限流。
6. **审计与合规**：审计已按组织隔离，但还缺"谁在什么 IP 改了什么"的字段级脱敏与保留策略；对外服务还需要隐私政策、数据导出与删除能力。
7. **可观测性**：目前只有 `/actuator/health`。需要错误率、慢请求、AI 调用失败率、磁盘与连接池告警。
8. **高可用**：设备注册表是单机内存、定时任务是单机扫描；多副本部署前必须先解决这两处（Redis 广播 + 分布式锁），否则会出现"设备在 A 副本、请求打到 B 副本"的假离线。

---

## 6. 上线前回归清单

用两个账号（A 属于组织 1，B 属于组织 2）验证：

- [ ] B 用 A 的 `accountId` 调 `/api/v1/mail/send` → 404，且 A 的"已发送"无新增；
- [ ] B 调 `/api/v1/agent/context` 传 A 的 `sessionId` → 404；
- [ ] B 连 `/ws/device` 注册 A 的 `deviceId` → 收到 `{"type":"error"}` 并断开，A 的设备仍在线；
- [ ] B 发 `{"type":"tool.result","jobId":<A 的 job>}` → A 的 job 状态不变；
- [ ] B 改/删 A 的草稿、技能、岗位 → 404，数据不变；
- [ ] 普通成员调 `PUT /api/v1/ai/config`、`POST /api/v1/mail/accounts`、`POST /api/v1/schedule/jobs` → 403；
- [ ] 公网直连伪造 `X-Forwarded-For` → 登录日志里记录的是真实来源；
- [ ] 连续 6 次错密码后，正确密码仍被拒且提示与"密码错误"一致；换 IP 后仍受 IP 维度限制；
- [ ] 上传 20MB 文本 → 被截断到 2000 片以内，接口不超时；
- [ ] 访问 `/doc.html`、`/v3/api-docs` → 404（默认关闭）。

---

## 7. 未做/已知限制

- 未改服务器监听地址、防火墙、nginx：涉及可用性，等你确认后再动；
- 未做依赖大版本升级：避免在无测试环境时引入回归；
- 未实现注册、充值、按组织角色：属于产品功能，不是本次修复范围，已在第 5 节列出设计要点；
- 设备 `deviceId` 仍由客户端生成，本轮用"绑定 owner + 拒绝抢占"兜住；更彻底的做法是服务端签发一次性配对码，建议在开放多用户前做；
- DNS rebinding 对 AI `baseUrl` 校验仍有余量：校验发生在保存时，解析结果可能变化。若要彻底解决，需在连接层固定已校验 IP。
