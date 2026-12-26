# RDWorkbench macOS 客户端（本地单机版）

`研发管理工作台-本地版.app` 的 SwiftUI 源码（macOS 14+，arm64）。

这个客户端不需要填写服务器地址：app 启动时由 `LocalServer.swift` 拉起同包里内嵌的 `workbench-server`
（`127.0.0.1:18080`，随包自带 jlink JDK21 运行时），然后用 `POST /api/v1/auth/local-login` 自动以本机管理员登录。
bundle id、数据目录、LaunchAgent 都与在线版隔离（`local.workbench.rd.lw`）。

## 构建

```bash
# 在仓库根目录先备好服务端 jar 与 jlink 运行时：
#   cd workbench-server && mvn -DskipTests package
#   LW_JAVA_HOME=/path/to/jdk-21 ./scripts/build-jre.sh
cd RDWorkbench && ./build.sh        # 编译 Swift → .build/研发管理工作台-本地版.app，并安装到 /Applications
cd .. && ./scripts/make-dmg.sh       # 生成 dist/研发管理工作台-本地版-<version>-arm64.dmg
```

`build.sh` 会把 `Resources/server/workbench-server.jar` 和 `Resources/jre/`（54MB）一起打进 app。
可用 `LW_SERVER_JAR`、`LW_JRE_HOME` 覆盖这两个源。

## 测试

```bash
tests/typecheck.sh               # swiftc -typecheck 全量（~200 源文件）
tests/unit/run-unit-tests.sh     # 纯逻辑单测（当前 475 个）
```

## 目录

| 路径 | 说明 |
|---|---|
| `Sources/App/App/LocalServer.swift` | 拉起内嵌 Java 服务、找空闲端口、生成/读 secret、退出时停掉 |
| `Sources/App/Remote/RemoteSession.swift` | 默认 `http://127.0.0.1:18080`，本地自动登录（重试 20s）、token 刷新 |
| `Sources/App/UI/Features/Settings/KbEmbeddingConfigCard.swift` | 设置 → 外部集成 →「知识库 · 向量检索」 |
| `Sources/App/Core/Database/Database.swift` | 客户端本地 SQLite（缓存/设置），数据在 `~/Library/Application Support/RDWorkbench_lw/workbench.db` |
| `tests/` | typecheck、单测与隔离 HOME 的端到端 smoke |
| `docs/架构说明.md` | 客户端结构说明 |

数据目录与目录隔离细节见仓库根 [README.md](../README.md)。
