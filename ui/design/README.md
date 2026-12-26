# ui/design · 设计稿

> 2026-12-19 整理。现行设计是 **v3「Atmosphere」**；v2 及过程稿已移入 `archive/`。

## 现行（v3「Atmosphere」，2026-12-18 起）

| 文件 | 内容 | 状态 |
|---|---|---|
| [DESIGN-SPEC.md](DESIGN-SPEC.md) | 首页规格（v3 初版：工具坞 / 顶栏 / Hero / 状态胶囊 / 周网格） | 规格稿 2026-12-18 |
| [DESIGN-SPEC-子页面.md](DESIGN-SPEC-子页面.md) | 13 个子页面的规格（胶囊状态条开场、模态表单、token 沿用） | 规格稿 2026-12-18 |
| [首页改版-v3微调-视觉稿.html](首页改版-v3微调-视觉稿.html) | **首页最新视觉稿**（在 v3 基础上并入「今日重点」） | **现行，2026-12-19 09:50** |
| [子页面-视觉稿.html](子页面-视觉稿.html) | 13 页子页面视觉稿（Dock 切换） | 现行，2026-12-18 |

- 首页「定稿看哪张」：**`首页改版-v3微调-视觉稿.html`**。`archive/首页改版-视觉稿.html` 是 v3 初版（12-18 23:06），
  `archive/首页改版-今日优先-视觉稿.html` 是 12-19 09:37 的探索稿，其「今日重点」已被合并进微调稿。
- 实现落点：`RDWorkbench/Sources/App/UI/DesignSystem/V3Theme.swift`、`V3Components.swift`；
  首页 Swift 代码 `UI/Features/Dashboard/`（2026-12-19 12:18 后对齐微调稿）。

## 历史归档

### `archive/`（设计文件，12 项）

| 文件 | 当时主题 | 日期 | 状态 |
|---|---|---|---|
| 设计规范.md + index.html + 设计评审-AppleHIG.md + assets/ | v2「Aurora Glass」规范 / 可交互稿 / HIG 评审 | 2026-12-04 | 被 v3 取代 |
| 聊天美化.html + 聊天页-落地清单.md | AI 助手聊天页美化稿与落地清单 | 2026-12-04 | 被 v3 AI 助手页取代 |
| 移动端规划.md + 移动端UI.html | 移动端 UI 规划 v1.1（Aurora Glass 沿用） | 2026-12-05 | 鸿蒙端现已按 v3 风格实现 |
| 后台管理系统设计.md + admin-console.html | 运营管理后台设计 v1（待拍板） | 2026-12-06 | 未实施的设计稿 |
| 首页改版-视觉稿.html | 首页 v3 初版视觉稿 | 2026-12-18 | 被 v3 微调替代（保留用于对比） |
| 首页改版-今日优先-视觉稿.html | 「今日优先」探索稿 | 2026-12-19 | 探索稿，已并入 v3 微调 |

### `../archive/`（截图）

- `ui/archive/screenshots-2026-12-04/` — v2 设计前的现状截图 19 张（`iShot_*`）。
- `ui/archive/previews-v2/` — v2 设计预览图 4 张（`app-dashboard.png` 等）。
