# workbench-server（本地单机版）

RDWorkbench 内嵌服务端：Spring Boot 3.5.7 / JDK 21 / SQLite（sqlite-jdbc）/ Lucene 10.4
（SmartCN BM25 + HNSW 向量，RRF 融合）。由 macOS app 的 `LocalServer.swift` 拉起，只监听 `127.0.0.1:18080`。

> 这是从在线版（PostgreSQL + pgvector + Redis）改出来的本地单机版：去掉了 Redis，数据库换成 SQLite，
> 向量检索换成 Lucene；功能模块一个都没删（work / kb / mail / resume / code / device / schedule / ai / skill / org / auth）。

## 运行（独立调试）

```bash
export JAVA_HOME=/path/to/jdk-21
mvn -DskipTests package

WB_DATA_DIR=/tmp/wb-data \
WB_SECRET_KEY=<32+ 字符随机串> \
WB_PORT=18080 \
java -jar target/workbench-server-0.1.0-SNAPSHOT.jar

# 免登录（app 启动时也用这个）：
curl -X POST http://127.0.0.1:18080/api/v1/auth/local-login -H 'Content-Type: application/json' -d '{}'
```

常用环境变量：`WB_DATA_DIR`（默认 `./local-data`）、`WB_PORT`（18080）、`WB_SECRET_KEY`、
`WB_LOCAL_ENABLED`（默认 true，本地免登录开关）、`WB_EMBEDDING_*`（没有设置页记录时的 embedding 回退）。

## 数据与迁移

- 主库：`$WB_DATA_DIR/workbench.db`（SQLite，WAL）
- 索引：`$WB_DATA_DIR/index/kb`（Lucene，可由 DB 重建）
- 文件：`$WB_DATA_DIR/kb-files`
- 迁移：`src/main/resources/db/migration-sqlite/V1__init.sql`（53 表/69 索引）、`V2__embedding_config.sql`
- Embedding 设置：`GET/PUT /api/v1/kb/embedding`、`POST /api/v1/kb/embedding/test`、`POST /api/v1/kb/embedding/reindex`
- API 文档：[docs/API.md](docs/API.md)（基线 v1，本地版示例）

## 测试与构建

```bash
mvn test                        # 45 个单测
mvn -DskipTests package         # 产出 target/workbench-server-0.1.0-SNAPSHOT.jar
```

整体架构与设计取舍见 [../docs/本地单机版技术方案-2026-12-25.md](../docs/本地单机版技术方案-2026-12-25.md)。
