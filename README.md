# 研发管理工作台 · 本地版（RDWorkbench_lw）

> macOS 原生、单机、开箱即用的研发管理工作台。一个 app 自带后端、SQLite 数据库、Lucene 检索索引和 JDK 运行时 —— 不装 Java、数据库、Redis、Docker，双击安装包就能用。

**下载安装包**：[GitHub Release v2.2.0](https://github.com/xcywwj/RDWorkbench/releases/tag/v2.2.0) 的附件 `RDWorkbench-Local-2.2.0-arm64.dmg`（约 200MB）｜[Gitee 仓库](https://gitee.com/xcywwj/rdworkbench)（源码镜像）｜[技术方案](docs/本地单机版技术方案-2026-12-25.md)

仓库：[GitHub](https://github.com/xcywwj/RDWorkbench) · [Gitee](https://gitee.com/xcywwj/rdworkbench)

## 功能

- 项目 / 任务 / 汇报 / 会议 / 日程 / 成员
- 知识库：文档切片 + 中文 BM25 + Lucene HNSW 语义检索（填了 embedding Key 才启用向量，否则只走关键词）
- AI 助手：工具调用、写操作确认卡、长期记忆、主动建议
- 招聘（简历）、邮箱、Git、代码工作区、SSH 运维、飞书、定时任务、技能
- 全部数据在本机：SQLite + Lucene，不依赖云服务

> 只做 macOS（macOS 14+，Apple Silicon）；不做手机端、不做多租户。

## 安装 & 第一次打开

1. 双击 dmg → 把 `研发管理工作台-本地版.app` 拖进「应用程序」
2. 双击图标：app 会自动拉起内嵌服务（`127.0.0.1:18080`），并自动以本机管理员登录，不需要账号密码
3. 需要 AI 能力时，在 **设置 → 外部集成 → AI 模型** 里填自己的模型 API Key；
   **设置 → 外部集成 → 知识库 · 向量检索** 里填方舟 embedding Key（不填也能用，只做关键词检索）
4. 想随时调整设置 → `设置 → 服务端连接` 里会显示「已连接 · 管理员」

> 未签名版本第一次打开：右键 app → 打开（或在「隐私与安全性」里点「仍要打开」）。
> 和在线版可以同时安装：bundle id、数据目录、端口、LaunchAgent 全部隔离，互不影响。

## 数据在哪

`~/Library/Application Support/RDWorkbench_lw/`

| 文件 | 说明 |
|---|---|
| `data/workbench.db` | SQLite 主库（唯一真源） |
| `data/index/kb/` | Lucene 知识库索引（派生数据，可由 SQLite 重建） |
| `data/kb-files/` | 上传的原始文件 |
| `logs/server.log` | 内嵌服务日志（排查问题先看这个） |
| `server-secret.key` / `vault.key` | 本机密钥，不要外传 |
| `~/.rdworkbench_lw/` | AI 助手工作区文件 |

- 端口：`127.0.0.1:18080`（被占会自动换 18080–18100 中空闲的端口）
- 退出 app 时会一起停掉内嵌的 Java 服务
- 在线版的数据在 `~/Library/Application Support/RDWorkbench/`，两者互不读取

## 技术栈

| 层 | 选型 |
|---|---|
| 客户端 | SwiftUI（macOS 14+，arm64） |
| 内嵌服务 | Spring Boot 3.5.7 / JDK 21（jlink 裁剪，约 54MB）/ MyBatis-Plus / Sa-Token（内存） |
| 数据 | SQLite 3.49（sqlite-jdbc，WAL） |
| 检索 | Lucene 10.4：BM25（SmartChineseAnalyzer）+ HNSW 向量，RRF 融合 |
| embedding | 方舟 `doubao-embedding-vision`，1024 维（设置页可改） |
| 打包 | `build.sh` 内置 `workbench-server.jar` + JRE；`scripts/make-dmg.sh` 生成 dmg |

## 从源码构建

需要：JDK 21、Maven 3.9（仓库自带 `tools/apache-maven-3.9.16`）、Xcode CommandLineTools。

```bash
# 1. 服务端
cd workbench-server && mvn -DskipTests package

# 2. 生成 app 内嵌的 JDK21 运行时（jlink）
LW_JAVA_HOME=/path/to/jdk-21 ../scripts/build-jre.sh

# 3. 编译 SwiftUI 客户端并组装 app（会安装到 /Applications 并启动）
cd ../RDWorkbench && ./build.sh

# 4. 打 dmg
cd .. && ./scripts/make-dmg.sh
```

测试：

- 服务端：`cd workbench-server && mvn test`
- 客户端类型检查：`RDWorkbench/tests/typecheck.sh`
- 客户端纯逻辑单测：`RDWorkbench/tests/unit/run-unit-tests.sh`

## 架构一览

```
研发管理工作台-本地版.app
  ├─ SwiftUI 客户端（原 RDWorkbench）
  ├─ Resources/jre/            jlink JDK 21 运行时
  ├─ Resources/server/         workbench-server.jar
  └─ LocalServer.swift 启动它 → 127.0.0.1:18080 → /actuator/health → 自动 local-login
       ├─ SQLite   ~/Library/Application Support/RDWorkbench_lw/data/workbench.db
       ├─ Lucene   ~/Library/Application Support/RDWorkbench_lw/data/index/kb
       └─ 文件      ~/Library/Application Support/RDWorkbench_lw/data/kb-files
```

更多设计取舍、向量库选型对比、共存隔离清单见[技术方案](docs/本地单机版技术方案-2026-12-25.md)。

## 发布

首个版本 v2.2.0 已发布：[GitHub Release](https://github.com/xcywwj/RDWorkbench/releases/tag/v2.2.0)（附件含 macOS 安装包）。仓库同步托管于 [GitHub](https://github.com/xcywwj/RDWorkbench) 与 [Gitee](https://gitee.com/xcywwj/rdworkbench)。

敏感信息脱敏与 Git 历史清理见 [docs/开源发布前检查清单.md](docs/开源发布前检查清单.md)。

## License

[MIT](LICENSE)
