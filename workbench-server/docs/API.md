# Workbench Server API（面向前端/展示端）

> 版本：v1 ｜ 更新：2026-12-04 ｜ 服务地址（当时）：`http://10.0.0.77:8080`
>
> ⚠️ **历史快照（2026-12-19 注）**：本文写于 2026-12-04（约 V15），**之后 V16–V29 新增的接口未收录**
> （如 `/code/repos`、`/inbox/*`、`/agent/suggestions/*`、邮件值守规则、proactive proposal 等），
> 服务地址也已改为 `http://api.workbench.example.com`（2026-12-18 迁云）。现行接口以
> `src/main/java/.../controller` 为准；springdoc 默认关闭，`WB_API_DOCS_ENABLED=true` 才开 `/doc.html`。
> 本文仅作字段结构与错误码参考。
>
> 本文面向 Mac / Windows / 手机展示端开发，描述所有可用接口、请求与响应字段、错误处理。

---

## 1. 基础约定

| 项 | 约定 |
|---|---|
| Base URL | `http://<host>:8080/api/v1` |
| 编码 | JSON（UTF-8），请求头 `Content-Type: application/json` |
| 鉴权 | 除 `POST /auth/login` 外，所有接口必须带 `Authorization: Bearer <token>` |
| 响应 | 统一 `{code, message, data, requestId}`，HTTP 状态恒 200，错误看 `code` |
| 分页 | 请求 `?page=1&size=20`（page 从 1 开始，size 上限 100）；响应 `{items,total,page,size}` |
| 时间 | ISO-8601 带时区，如 `2026-12-04T19:12:58.666+08:00`；日期用 `2026-12-04` |
| ID | 后端 `Long`，当前数值小可直接当 number；前端按 string 处理更稳 |
| 幂等 | 写接口后续支持 `Idempotency-Key`；当前未启用，重试需自行去重 |
| 错误追踪 | 响应头与 body 都有 `requestId`，报障时提供该值 |

### 1.1 响应示例

```json
{
  "code": 0,
  "message": "ok",
  "data": { },
  "requestId": "8e5c0874"
}
```

### 1.2 错误码

| code | 含义 | 前端处理 |
|---|---|---|
| 0 | 成功 | — |
| 40000 | 参数错误 | 展示 `message`，定位到字段 |
| 40001 | 当前状态不允许该操作 | 提示，刷新详情 |
| 40100 | 未登录 / token 过期 | 清 token，跳登录 |
| 40101 | 用户名或密码错误 | 展示错误 |
| 40102 | 账号被禁用 | 展示错误 |
| 40103 | 登录失败次数过多 | 提示稍后再试 |
| 40300 | 无权访问该资源 | 提示无权限 |
| 40400 | 资源不存在 | 提示并返回列表 |
| 40900 | 数据已被修改（版本冲突） | 刷新详情后让用户重试 |
| 40901 | 数据已存在 | 展示错误 |
| 50000 | 服务器内部错误 | 提示，附 `requestId` |

### 1.3 多端与工作空间

- `clientType` 固定取值 `mac` / `win` / `mobile`；同一端再次登录会顶掉该端旧会话，三端互不影响。
- token 有效期 30 天，不因不活跃提前失效。
- `orgId` 由服务端从登录会话注入，**请求里不要传**；切换工作空间用 `POST /orgs/{id}/switch`，只影响当前端。
- 所有业务查询自动按当前工作空间过滤；新空间看不到其他空间的数据。

---

## 2. 认证

### 2.1 登录

`POST /auth/login`（匿名）

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| username | string | 是 | 用户名 |
| password | string | 是 | 密码 |
| clientType | string | 是 | `mac` / `win` / `mobile` |
| deviceName | string | 否 | 设备名，如 `MacBook Pro` |

```json
{ "username": "admin", "password": "admin123", "clientType": "mac", "deviceName": "MacBook Pro" }
```

响应：

```json
{
  "code": 0,
  "message": "ok",
  "data": {
    "token": "51de8d79-49ef-4963-b334-10800ee6f95b",
    "expiresIn": 2592000,
    "user": { "id": 1, "username": "admin", "nickname": "管理员", "avatar": "", "orgId": 1, "roles": ["OWNER"] }
  },
  "requestId": "8e5c0874"
}
```

客户端保存 `token`（macOS Keychain / Windows DPAPI / 手机 KeyStore 或加密存储），后续请求带 `Authorization: Bearer <token>`。

### 2.2 退出

`POST /auth/logout` → `data: null`

### 2.3 当前用户

`GET /auth/me`

```json
{ "id": 1, "username": "admin", "nickname": "管理员", "avatar": "", "orgId": 1, "roles": ["OWNER"] }
```

### 2.4 修改密码

`PUT /auth/password`

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| oldPassword | string | 是 | 原密码 |
| newPassword | string | 是 | ≥8 位，至少含字母和数字 |

成功后**该账号所有端下线**，客户端需清 token 重新登录。

### 2.5 在线设备

`GET /auth/sessions`

```json
[
  { "clientType": "mac", "deviceName": "MacBook Pro", "lastSeen": "2026-12-04T19:12:52.079+08:00", "status": 1, "current": true }
]
```

### 2.6 踢下线

`DELETE /auth/sessions/{clientType}`（`mac` / `win` / `mobile`）

---

## 3. 工作空间（org）

### 3.1 列表

`GET /orgs`

```json
[
  { "id": 1, "name": "个人", "kind": "personal", "note": "默认工作空间", "sort": 0, "enabled": true, "ownerUserId": null, "current": true },
  { "id": 2, "name": "测试单位", "kind": "company", "note": "", "sort": 0, "enabled": true, "ownerUserId": 1, "current": false }
]
```

### 3.2 当前

`GET /orgs/current` → 单个 OrgVO

### 3.3 新建

`POST /orgs`

```json
{ "name": "测试单位", "kind": "company", "note": "可选" }
```

`kind` 可选 `personal` / `company`，默认 `company`。创建者自动成为 owner。

### 3.4 改名 / 排序 / 停用

`PATCH /orgs/{id}`（仅 owner）

```json
{ "name": "新名字", "sort": 10, "enabled": true }
```

所有字段可选。

### 3.5 切换

`POST /orgs/{id}/switch` → 返回切换后的 OrgVO

切换后，后续业务接口的 `orgId` 变为该空间；其他端不受影响。

---

## 4. 项目（projects）

### 4.1 分页

`GET /work/projects?page=1&size=20&keyword=&status=`

| 参数 | 说明 |
|---|---|
| keyword | 匹配 name / summary |
| status | 精确匹配，如 `进行中` |

```json
{
  "items": [
    { "id": 1, "name": "分离式改造", "summary": "后端 Java 化", "status": "进行中", "owner": "xcy",
      "progress": 80, "startDate": null, "dueDate": null, "risk": "", "repoIds": "",
      "updatedAt": "2026-12-04T19:13:58.245+08:00", "version": 2 }
  ],
  "total": 1, "page": 1, "size": 20
}
```

### 4.2 详情

`GET /work/projects/{id}` → ProjectVO

### 4.3 新建

`POST /work/projects`

| 字段 | 必填 | 说明 |
|---|---|---|
| name | 是 | ≤128 |
| summary | 否 | ≤1024 |
| status | 否 | 默认 `进行中` |
| owner | 否 | |
| progress | 否 | 0–100，默认 0 |
| startDate / dueDate | 否 | `2026-12-04` |
| risk | 否 | ≤512 |

### 4.4 更新

`PATCH /work/projects/{id}`

所有业务字段可选，**`version` 必填**（从详情/列表拿到的当前版本）。

```json
{ "progress": 90, "version": 2 }
```

- 成功：返回更新后的 ProjectVO，`version` 自增。
- 版本过期：`40900`，客户端应重新拉详情，让用户确认后重试。

### 4.5 删除

`DELETE /work/projects/{id}` → 逻辑删除，列表不再返回

---

## 5. 任务（tasks）

### 5.1 分页

`GET /work/tasks?page=1&size=20&projectId=&status=&keyword=`

```json
{
  "items": [
    { "id": 1, "projectId": 1, "title": "写 V1 迁移", "detail": "", "assignee": "",
      "status": "待办", "priority": "高", "dueDate": null, "sort": 0,
      "updatedAt": "2026-12-04T19:12:58.980+08:00", "version": 0 }
  ],
  "total": 1, "page": 1, "size": 20
}
```

### 5.2 详情 / 新建 / 更新 / 删除

- `GET /work/tasks/{id}`
- `POST /work/tasks`：`title` 必填；`projectId`、`detail`、`assignee`、`status`（默认 `待办`）、`priority`（默认 `中`）、`dueDate`、`sort` 可选
- `PATCH /work/tasks/{id}`：字段可选 + `version` 必填
- `DELETE /work/tasks/{id}`：逻辑删除

---

## 6. 成员（members）

- `GET /work/members?page=1&size=20&keyword=&status=`
- `GET /work/members/{id}`
- `POST /work/members`：`name` 必填；`role`、`email`、`status`（默认 `在岗`）、`load`、`note` 可选
- `PATCH /work/members/{id}`：字段可选（无 version）
- `DELETE /work/members/{id}`：物理删除

```json
{ "id": 1, "name": "张三", "role": "后端", "email": "zhang@x.com", "status": "在岗",
  "load": 0, "note": "", "updatedAt": "2026-12-04T19:57:47.830+08:00" }
```

---

## 7. 汇报（reports）

- `GET /work/reports?page=1&size=20&kind=&keyword=`
- `GET /work/reports/{id}`
- `POST /work/reports`：`title` 必填；`memberId`、`kind`、`content`、`reportDate`（默认当天）可选
- `PATCH /work/reports/{id}`：字段可选
- `DELETE /work/reports/{id}`

```json
{ "id": 1, "memberId": 0, "kind": "周报", "title": "周报 12-04", "content": "完成 S2",
  "reportDate": "2026-12-04", "updatedAt": "2026-12-04T19:57:47.917+08:00" }
```

列表按 `reportDate` 倒序。

---

## 8. 会议（meetings）

- `GET /work/meetings?page=1&size=20&keyword=`
- `POST /work/meetings`：`title` 必填；`meetDate`（默认当天）、`attendees`、`minutes` 可选
- `PATCH /work/meetings/{id}` / `DELETE /work/meetings/{id}`

```json
{ "id": 1, "title": "周会", "meetDate": "2026-12-04", "attendees": "全员",
  "minutes": "排期确认", "updatedAt": "2026-12-04T19:57:47.983+08:00" }
```

---

## 9. 日程（events）

- `GET /work/events?page=1&size=20&from=2026-12-01T00:00:00+08:00&to=2026-12-31T23:59:59+08:00`
  - `from` / `to` 可选，按 `startAt` 过滤
- `POST /work/events`：`title` 必填；`startAt`、`endAt`、`note` 可选
- `PATCH /work/events/{id}` / `DELETE /work/events/{id}`

```json
{ "id": 1, "title": "评审会", "startAt": "2026-12-05T10:00:00+08:00",
  "endAt": "2026-12-05T11:00:00+08:00", "note": "", "updatedAt": "2026-12-04T19:57:48.074+08:00" }
```

列表按 `startAt` 升序。

---

## 10. 审计（audit）

`GET /audit?page=1&size=20&action=&userId=`（仅 OWNER / ADMIN）

| 参数 | 说明 |
|---|---|
| action | 精确匹配，如 `project.create` |
| userId | 操作人 |

```json
{
  "items": [
    { "id": 1, "userId": 1, "action": "project.create", "target": "ProjectService.create",
      "detail": "[{\"name\":\"审计验证项目\",...}]", "ip": "10.168.1.125",
      "createdAt": "2026-12-04T19:57:59.800+08:00" }
  ],
  "total": 1, "page": 1, "size": 20
}
```

已覆盖的动作：`project.*`、`task.*`、`member.*`、`report.*`、`meeting.*`、`event.*`、`org.create/update/switch`。

---

## 11. 增量同步（sync）

### 11.1 拉取变更

`GET /sync/changes?since=0&entities=project,task&limit=200`

| 参数 | 说明 |
|---|---|
| since | 上次拿到的 `lastSeq`，首次传 0 |
| entities | 逗号分隔，可选，如 `project,task`；不传表示全部 |
| limit | 1–500，默认 200 |

```json
{
  "changes": [
    { "seq": 1, "entity": "project", "entityId": 4, "op": "I", "version": 0, "createdAt": "2026-12-04T20:03:50.245+08:00" },
    { "seq": 2, "entity": "project", "entityId": 4, "op": "U", "version": 1, "createdAt": "2026-12-04T20:03:50.441+08:00" },
    { "seq": 3, "entity": "project", "entityId": 4, "op": "D", "version": 0, "createdAt": "2026-12-04T20:03:50.547+08:00" }
  ],
  "lastSeq": 3
}
```

### 11.2 语义

- `op`：`I` 新增、`U` 更新、`D` 删除。
- 变更按 `seq` 升序；客户端保存 `lastSeq`，下次带 `since=lastSeq`。
- 只返回当前工作空间的数据；切换空间后把本地 `lastSeq` 重置为 0 并重拉列表。
- 当前覆盖 `project`、`task`；member / report / meeting / event 后续接入。

### 11.3 客户端用法

```text
启动：先 GET 各实体列表（全量），把 since 记为 0
轮询：每 5 秒 GET /sync/changes?since=<lastSeq>
收到 I/U：按 entityId 重拉该实体详情，刷新列表项
收到 D：从列表移除该 entityId
结束后 lastSeq = 响应.lastSeq；为空则保持原值
```

---

## 12. 知识库（kb）

知识库面向两类使用：AI 检索（RAG 上下文）与个人搜索。语料按来源分类：项目文档、技术方案、日志、会议纪要、员工沟通、AI 记忆。

### 12.1 文档列表

`GET /kb/documents?page=1&size=20&kind=&keyword=`

| 参数 | 说明 |
|---|---|
| kind | `doc` / `tech` / `note` / `log` / `meeting` / `talk` / `memory` |
| keyword | 匹配标题与标签 |

列表返回 `content` 前 200 字；详情返回全文。

### 12.2 文档详情

`GET /kb/documents/{id}` → KbDocumentVO

### 12.3 新建文档

`POST /kb/documents`

```json
{
  "title": "分离式架构方案",
  "kind": "tech",
  "tags": "架构,知识库",
  "content": "正文……",
  "sourceType": "manual",
  "sourceId": null
}
```

创建后自动切片入库，可立即被检索。

### 12.4 更新 / 删除 / 重建索引

- `PATCH /kb/documents/{id}`：字段可选；`content` 变更后旧切片自动删除重建。
- `DELETE /kb/documents/{id}`：逻辑删除并清理切片。
- `POST /kb/documents/{id}/reindex`：强制重建单篇切片。
- `POST /kb/reindex-all`：批量重建当前空间全部文档的切片（接入 embedding 或调整切片策略后补历史数据）。

### 12.5 检索

`POST /kb/search`

```json
{ "query": "向量", "topK": 5 }
```

```json
[
  { "chunkId": 12, "documentId": 2, "title": "分离式架构方案",
    "snippet": "……检索采用关键词与向量混合召回……", "score": 0.7 }
]
```

- 当前已接入方舟多模态 embedding：写入时生成 1024 维向量，检索为「关键词 TopK ∪ 向量 TopK → RRF 融合」，接口不变。配置项：

```yaml
wb:
  embedding:
    enabled: true
    base-url: https://ark.cn-beijing.volces.com/api/v3
    api-key: <ARK_API_KEY>
    model: doubao-embedding-vision-251215
    path: /embeddings/multimodal
    dimensions: 1024
```

- 维度固定 1024：pgvector 的 HNSW 索引上限 2000 维，方舟接口通过 `dimensions` 参数输出 1024 维。
- 未配置或调用失败时自动降级为纯关键词，不影响可用性。
- 接入或换模型后用 `POST /kb/reindex-all` 补齐历史切片向量。

### 12.6 统计

`GET /kb/stats` → `{ "documents": 2, "chunks": 3 }`

### 12.8 多源同步

`POST /kb/sync` → `{ "documents": 6 }`

把当前工作空间的汇报、会议、员工沟通、AI 记忆同步为知识库文档：

- 以 `source_type + source_id` 去重；
- 内容未变跳过，变化则重建切片；
- 返回值是本次扫描到的源记录数。

### 12.9 语料接入规划

| 来源 | 方式 | 状态 |
|---|---|---|
| 项目文档 / 技术方案 / 笔记 | 直接写 `kb_document` | 已支持 |
| 汇报、会议纪要、员工沟通、AI 记忆 | `source_type + source_id` 引用原表，正文同步切片 | 已支持（`/kb/sync`） |
| 邮件、Git 提交 | 待定，量大需增量策略 | 后续 |

---

## 13. Agent（对话）

### 13.1 流式对话

`POST /agent/chat`（`Accept: text/event-stream`，SSE）

```json
{ "sessionId": null, "message": "下周上线计划是什么", "useKnowledge": true, "topK": 4 }
```

- `sessionId` 为空则新建会话，标题取消息前 20 字。
- `useKnowledge` 默认 true：先检索知识库，把片段放进 system prompt。
- `topK` 1–10，默认 4。

SSE 事件序列：

```text
event: session   data: {"id":1,"title":"下周上线计划是什么"}
event: thinking  data: {"text":"用户问下周上线计划……"}   # 推理模型才有，多次，可折叠展示
event: tool      data: {"name":"list_projects","ok":true}  # 读工具执行结果
event: delta     data: {"text":"根据"}                    # 多次
event: done      data: {"tokens":421,"durationMs":1286}
event: confirm.required data: {"id":1,"tool":"create_task","arguments":"{\"title\":\"整理知识库\"}","status":"pending"}
event: error     data: {"code":40001,"message":"未配置 chat 模型（wb.chat.model）"}
```

客户端按事件名分流：`thinking` 展示思考过程（可折叠）、`delta` 追加正文、`tool` 显示“正在查询/已查询”、`confirm.required` 弹确认卡、`done` 结束。落库的 assistant 消息只包含最终正文。

### 13.2 会话与消息

- `GET /agent/sessions` → `[{id,title,updatedAt}]`，最近 50 条
- `GET /agent/sessions/{id}/messages` → `[{id,role,content,createdAt}]`

### 13.3 上下文调试

`POST /agent/context`：返回组装后的模型消息与检索命中，**不调用模型**，用于排查 RAG 效果。

```json
{
  "messages": [ {"role":"system","content":"……知识库片段：【周会】排期确认……"}, {"role":"user","content":"下周上线计划是什么"} ],
  "hits": [ {"title":"周会","snippet":"排期确认：下周三上线知识库","score":0.0164} ]
}
```

### 13.4 配置

```yaml
wb:
  chat:
    enabled: true
    base-url: http://llm.workbench.example.com/v1
    api-key: <OPENAI_COMPATIBLE_KEY>
    model: deepseek-v4-flash
    path: /chat/completions
```

- 任意 OpenAI 兼容网关都可接：`base-url` 末尾到 `/v1`，服务端自动拼 `/chat/completions`。
- 火山方舟的 chat 必须填「推理接入点」`ep-xxxx`，不能直接填模型名；自建网关直接填模型名。
- 推理模型返回 `reasoning_content`，服务端转成 `thinking` 事件，不写入数据库。
- 未配置 `model` 时 `/agent/chat` 返回 `40001 未配置 chat 模型`，但 `/agent/context` 仍可验证 RAG。

---

### 13.5 工具与确认卡

内置工具：

| 工具 | 类型 | 说明 |
|---|---|---|
| `list_projects` | 读 | 列出当前空间项目（limit 1–10） |
| `list_tasks` | 读 | 列出任务，可按 `status` 过滤 |
| `search_knowledge` | 读 | 检索知识库（query/topK） |
| `create_task` | 写 | 创建任务（title/priority/projectId），需确认 |
| `update_task` | 写 | 更新任务状态/优先级（taskId），需确认 |

- 读工具由服务端自动执行，结果回注同一轮对话，SSE 发 `tool` 事件。
- 写工具不直接执行：SSE 发 `confirm.required`，落 `agent_confirmations`（pending），本轮结束。
- 确认接口：

```text
GET  /agent/confirmations?status=pending      → 待确认列表
POST /agent/confirmations/{id}/decide
     {"approve": true}                        → 执行并返回结果
     {"approve": false}                       → rejected
```

确认执行在请求线程完成（需要登录上下文），返回 `{status:"approved", result:"任务已创建：…"}`。

---

## 14. 设备执行器（device）

服务端不直接执行客户端机器上的命令。桌面客户端通过 WebSocket 注册为「设备」，服务端只下发任务、接收结果。

### 14.1 连接

```text
ws://<host>:8080/ws/device?token=<登录 token>
```

连接后发送注册消息：

```json
{ "type": "register", "deviceId": "mac-xcy-01", "name": "MacBook Pro",
  "clientType": "mac", "capabilities": ["git", "shell", "ssh"] }
```

服务端回 `{"type":"registered","deviceId":"mac-xcy-01"}`。

### 14.2 消息协议

| 方向 | type | 字段 | 说明 |
|---|---|---|---|
| 客户端 → 服务端 | `register` | deviceId/name/clientType/capabilities | 注册或重连 |
| 服务端 → 客户端 | `tool.invoke` | jobId/tool/arguments | 下发任务 |
| 客户端 → 服务端 | `tool.result` | jobId/ok/output | 回传结果 |
| 客户端 → 服务端 | `heartbeat` | — | 保活，更新 lastSeen |

客户端断线后服务端把设备标记为离线；离线时下发返回 `40001 设备不在线`。

### 14.3 接口

- `GET /devices` → 设备列表（含在线状态、能力清单、最后在线时间）
- `POST /devices/{deviceId}/exec` → 创建任务并下发

```json
{ "tool": "shell", "arguments": "{\"cmd\":\"uptime\"}" }
```

响应：

```json
{ "id": 1, "deviceId": "mac-xcy-01", "tool": "shell", "status": "pending", "result": "" }
```

- `GET /devices/jobs/{id}` → 任务状态：`pending` → `succeeded` / `failed`，`result` 为客户端回传内容。

### 14.4 安全边界

- 服务端不存 SSH 私钥/本机凭据，只下发任务。
- 客户端执行前应按自身白名单校验 `tool`，高危动作需本地确认。
- 设备会话在单实例内存；多副本部署需要 Redis 广播（当前未做）。

---

## 15. 员工沟通与 AI 记忆

### 15.1 员工沟通（talks）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/work/talks?page=&size=&keyword=` | 分页，按沟通日期倒序 |
| GET | `/work/talks/{id}` | 详情 |
| POST | `/work/talks` | 新建 |
| PATCH | `/work/talks/{id}` | 更新 |
| DELETE | `/work/talks/{id}` | 删除 |

```json
{ "memberId": 0, "title": "与李四 1on1", "content": "讨论绩效目标与转正时间。", "talkDate": "2026-12-04" }
```

### 15.2 AI 记忆（memories）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/work/memories?page=&size=&kind=&keyword=` | 分页 |
| GET | `/work/memories/{id}` | 详情 |
| POST | `/work/memories` | 新建 |
| PATCH | `/work/memories/{id}` | 更新 |
| DELETE | `/work/memories/{id}` | 删除 |

```json
{ "kind": "preference", "content": "喜欢先看结论，再看细节。", "source": "manual" }
```

这两类数据可通过 `POST /kb/sync` 同步进知识库，参与检索。员工沟通默认仅当前工作空间可见，后续按角色收紧。

---

## 16. 简历、设置与定时任务

### 16.1 简历（resume）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/resume/candidates?page=&size=&keyword=&status=` | 候选人分页 |
| GET | `/resume/candidates/{id}` | 详情 |
| POST | `/resume/candidates` | 新建 |
| PATCH | `/resume/candidates/{id}` | 更新 |
| DELETE | `/resume/candidates/{id}` | 删除（连带问答/附件记录） |
| POST | `/resume/candidates/bulk` | 批量导入（迁移用），返回 `{imported,idMap}` |
| GET | `/resume/screens?candidateId=` | 筛选报告 |
| GET | `/resume/qa?candidateId=` | 面试问答 |
| POST | `/resume/qa/bulk` | 批量导入问答 |
| POST | `/resume/files/bulk` | 批量导入简历附件记录 |
| GET/POST | `/resume/jobs` | 岗位列表 / 新建 |
| PATCH/DELETE | `/resume/jobs/{id}` | 更新 / 删除 |
| POST | `/resume/jobs/bulk` | 批量导入岗位 |

迁移约定：`bulk` 请求体是数组，候选人带 `clientId`（本地 SQLite id），响应 `idMap` 给出 本地 id → 服务端 id 的映射；问答与附件用服务端 id 作为 `clientCandidateId` 提交。

### 16.2 设置

设置统一存 `sys_setting`，按 `org_id + scope + skey` 唯一，客户端后续全部读库。

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/settings?scope=client` | 返回 `{key: value}` |
| PUT | `/settings` | `{scope,key,value}` 单条写入 |
| POST | `/settings/bulk` | `{scope, items:{k:v}}` 批量写入 |

敏感值（API key、邮箱授权码、飞书密钥）**不进服务端**，仍由客户端 `SecretVault` 本机加密保存。

### 16.3 定时任务

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/schedule/jobs` | 任务列表 |
| POST | `/schedule/jobs` | 新建 |
| PATCH | `/schedule/jobs/{id}` | 更新 |
| DELETE | `/schedule/jobs/{id}` | 删除 |
| POST | `/schedule/jobs/{id}/run` | 立即执行一次 |
| GET | `/schedule/runs?jobId=` | 执行记录（最近 50 条） |

- `cronExpr` 是 6 段 Spring 表达式（秒 分 时 日 月 周），例如 `0 */30 * * * *` 表示每 30 分钟。
- 内置 handler：`kb.sync`（汇报/会议/沟通/记忆 → 知识库）。
- 调度用 `@Scheduled` 每 30 秒扫描启用的任务，按 cron 判断到期；**不引 xxl-job**（它需要独立调度中心 admin + executor，适合多实例分布式场景；当前单机 3.3G 内存，多一套服务不划算）。

---

## 17. 展示端接入建议

1. **启动流程**：本地读 token → 调 `GET /auth/me` 校验 → 成功进入主界面；40100 则跳登录。
2. **token 存储**：macOS Keychain、Windows DPAPI、手机 KeyStore；不要明文写配置文件。
3. **401 统一处理**：拦截器收到 40100 → 清 token → 跳登录；不要自动无限重试。
4. **409 统一处理**：拦截器收到 40900 → 重新拉详情 → 提示“数据已更新，请确认后重试”。
5. **请求头**：`Authorization: Bearer <token>`、`X-Request-Id`（可选，便于排查）。
6. **分页**：列表页优先用 page/size；邮件等大表后续会加 cursor。
7. **时间**：直接按 ISO-8601 解析；展示时区统一 `Asia/Shanghai`。
8. **切换工作空间**：先调 `POST /orgs/{id}/switch`，成功后清空本地业务缓存并重拉列表。
9. **多端**：同一账号在三端各有一个会话；改密会全端下线，需提示用户。
10. **错误提示**：展示 `message`，并附 `requestId` 便于后端排查。

---

## 18. 变更记录

| 日期 | 变更 |
|---|---|
| 2026-12-04 | v1：认证、org、project、task、member、report、meeting、event、audit 上线 |
| 2026-12-04 | 增加 `/sync/changes` 增量同步（project / task） |
| 2026-12-04 | 增加知识库：`/kb/documents`、`/kb/search`、`/kb/stats` |
| 2026-12-04 | 增加 Agent：`/agent/chat`（SSE）、`/agent/sessions`、`/agent/context` |
| 2026-12-04 | Agent 工具与确认卡：`list_projects`/`list_tasks`/`search_knowledge`/`create_task`/`update_task`、`/agent/confirmations` |
| 2026-12-04 | 设备执行器：`/ws/device`、`/devices`、`/devices/{id}/exec`、`/devices/jobs/{id}` |
| 2026-12-04 | 员工沟通 `/work/talks`、AI 记忆 `/work/memories` |
| 2026-12-04 | 简历 `/resume/*`、设置 `/settings`、定时任务 `/schedule/*` |
