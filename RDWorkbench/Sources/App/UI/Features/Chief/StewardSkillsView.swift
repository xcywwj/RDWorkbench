// 技能库页：左侧技能列表 + 右侧编辑器（步骤 / 领域 / 动作白名单 / 本机授权 / 绑定模板），顶部是工作区与技能包入口。
//
// 分层：UI/Features/Chief 的页面层。执行委托 Service/AI 的 SkillRunner，导入导出委托 SkillPack，
// 白名单目录来自 StewardTools（唯一动作目录）；这里只负责编辑与触发。
// 维护注意：保存技能会覆盖执行配置（overwriteExec: true）；导入后要重新 load 正在编辑的那条；
// 同名不同 slug 的存量技能会在列表里标「同名×N」，顶部可以一键归并（StewardSkillDedupe）；
// 「允许本机执行」是敏感开关：默认关闭，开启后该技能能跑命令 / 改文件，保存前想清楚要不要给。

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct StewardSkillsView: View {
    @EnvironmentObject var store: Store

    @State private var selectedId: Int64 = 0
    @State private var name = ""
    @State private var whenToUse = ""
    @State private var summary = ""
    @State private var steps = ""
    @State private var scope = "general"
    @State private var tools: String = ""          // 逗号分隔的动作白名单
    @State private var template: String = ""       // 绑定的任务模板 slug
    @State private var allowLocal = false          // 允许该技能调用本机动作（默认关闭）
    @State private var savedAt = ""
    @State private var savedIsWarning = false
    @State private var runTarget: StewardSkill?
    // 技能包（导出 / 导入）：提示走页面原有的小字 hint，明细弹一张结果卡
    @State private var packNote = ""
    @State private var packNoteOk = true
    @State private var packResult: SkillPackResult?
    @State private var showPackResult = false

    private var selected: StewardSkill? { store.stewardSkills.first { $0.id == selectedId } }

    /// 白名单里已勾选的动作（含本机动作；hermes 工具名已归一到我们的 kind）
    private var toolSet: Set<String> {
        Set(tools.split(separator: ",").map { StewardTools.canonicalKind(String($0).trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.isEmpty })
    }

    /// 本机动作（编辑器里的第二组 chips，需先打开「允许本机执行」）
    private var localTools: [StewardTools.Tool] {
        StewardTools.localKinds.compactMap { StewardTools.tool($0) }
    }

    /// 同名技能分组（历史存量：迁移来的 + 文件来的可能同名不同 slug）
    private var duplicateGroups: [[StewardSkill]] { StewardSkillDedupe.duplicateGroups(store.stewardSkills) }

    /// 名称（归一后）→ 同名条数，列表里逐行标「同名×N」
    private var duplicateCounts: [String: Int] {
        var map: [String: Int] = [:]
        for group in duplicateGroups {
            guard let name = group.first?.name else { continue }
            map[StewardSkillDedupe.canonicalName(name)] = group.count
        }
        return map
    }

    private func duplicateCount(_ s: StewardSkill) -> Int {
        duplicateCounts[StewardSkillDedupe.canonicalName(s.name)] ?? 0
    }

    private func toggleTool(_ kind: String) {
        var set = toolSet
        if set.contains(kind) { set.remove(kind) } else { set.insert(kind) }
        // 按目录顺序输出（普通动作在前、本机动作在后），保证存进库的白名单稳定
        let order = StewardTools.skillKinds + StewardTools.localKinds
        tools = order.filter { set.contains($0) }.joined(separator: ",")
    }

    /// 工作区入口：技能/人设/记忆都在 ~/.rdworkbench_lw 目录里，可直接在编辑器里改
    /// 技能包入口：把技能打包成 .zip 分享给别人，或导入别人分享的包
    private var workspaceBar: some View {
        HStack(alignment: .top, spacing: 10) {
            DSIconTile(systemName: "folder", tint: DSColor.primary,
                       soft: DSColor.primarySoft, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text("工作区 ~/.rdworkbench_lw")
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DSColor.text)
                Text("技能文件放 skills/ 目录：既支持平铺的 <名字>.md，也支持 hermes 官方/社区布局 `<分类>/<技能>/SKILL.md`（最多 3 层）。拷进去或点「导入技能目录…」，再点「从文件重新载入」就能用；人设与记忆分别是 SOUL.md、USER.md、MEMORY.md。")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button("导入技能目录…") { importSkillFolder() }
                        .buttonStyle(.dsSecondary)
                        .help("选 hermes 技能目录（含 SKILL.md）或单个 .md；只复制技能正文，不执行技能包里的脚本")
                    Button("导出技能包…") { exportSkillPack(store.stewardSkills.filter { $0.enabled == 1 }) }
                        .buttonStyle(.dsSecondary)
                        .disabled(store.stewardSkills.isEmpty)
                        .help("把启用中的技能打包成 .zip，别人导入后就能用（同名技能只导一条）")
                    Button("导入技能包…") { importSkillPack() }
                        .buttonStyle(.dsSecondary)
                        .help("导入别人分享的技能包（同名技能会被更新，越权动作会被丢弃）")
                    if !duplicateGroups.isEmpty {
                        Button("合并同名技能（\(duplicateGroups.count) 组）") { mergeSameNameSkills() }
                            .buttonStyle(.dsSecondary)
                            .help("同名不同 slug 的存量技能合并成一条：保留启用中 / 常用的一条，空字段用另一条补齐，重复的删掉")
                    }
                    Spacer(minLength: 0)
                }
                if !packNote.isEmpty {
                    Text(packNote)
                        .font(DSFont.caption)
                        .foregroundStyle(packNoteOk ? DSColor.successText : DSColor.dangerText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if packResult != nil {
                        Button("查看导入详情") { showPackResult = true }
                            .buttonStyle(.plain)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.primary)
                    }
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                Button("打开目录") {
                    StewardWorkspace.reveal(path: StewardWorkspace.skillsDir.path)
                }
                .buttonStyle(.dsSecondary)
                Button("从文件重新载入") {
                    StewardWorkspace.sync(store: store)
                }
                .buttonStyle(.dsSecondary)
            }
        }
        .padding(12)
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(DSColor.divider, lineWidth: 1)
        )
    }

    // MARK: 技能包（导出 / 导入）

    /// 导出：NSSavePanel 选目标 zip（默认文件名带日期），打包在后台队列跑，不卡界面
    private func exportSkillPack(_ skills: [StewardSkill]) {
        packNote = ""
        packResult = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "研发工作台-技能包-\(DateUtil.today())"
        panel.canCreateDirectories = true
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let n = try SkillPack.export(skills: skills, to: url)
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    let bytes = Double((attrs?[.size] as? Int64) ?? 0)
                    DispatchQueue.main.async {
                        packNoteOk = true
                        packNote = "✅ 已导出 \(n) 个技能：\(url.lastPathComponent)（\(String(format: "%.0f", bytes / 1024)) KB）"
                    }
                } catch {
                    DispatchQueue.main.async {
                        packNoteOk = false
                        packNote = "❌ 导出失败：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    /// 导入 hermes / 社区技能：选目录（含 SKILL.md）或单个 .md，复制进工作区后立刻同步入库。
    /// 只复制技能正文（.md）：hermes 的 scripts/ 在这里执行不了，复制过来只会造成误解。
    private func importSkillFolder() {
        packNote = ""
        packResult = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.folder, .plainText]
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "导入技能"
        panel.message = "选 hermes 技能目录（含 SKILL.md）或单个 .md 文件。只导入技能正文；导入不会自动获得本机执行权，需要本机能力时到技能库手动勾选「允许本机执行」"
        panel.begin { resp in
            guard resp == .OK else { return }
            DispatchQueue.main.async {
                var copied = 0
                var skipped: [String] = []
                for url in panel.urls {
                    let r = StewardWorkspace.importSkillBundle(from: url)
                    copied += r.copied
                    skipped.append(contentsOf: r.skipped)
                }
                StewardWorkspace.sync(store: store)
                if let s = store.stewardSkills.first(where: { $0.id == selectedId }) { load(s) }
                packNoteOk = skipped.isEmpty
                if copied > 0 {
                    packNote = "✅ 已导入 \(copied) 个技能文件" +
                        (skipped.isEmpty ? "" : "（跳过 \(skipped.count) 个：\(skipped.prefix(2).joined(separator: "；"))）") +
                        (skipped.isEmpty ? "" : "")
                } else {
                    packNote = "❌ 没有导入技能" + (skipped.isEmpty ? "" : "：\(skipped.prefix(2).joined(separator: "；"))")
                }
            }
        }
    }

    /// 导入：NSOpenPanel 只允许 .zip；同名技能按「更新」处理，结果里明确列出条数
    private func importSkillPack() {
        packNote = ""
        packResult = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择技能包"
        panel.message = "选择 .zip 技能包（同名技能会更新，越权动作会被丢弃）。导入不会自动获得本机执行权，需要在技能库手动勾选「允许本机执行」"
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            DispatchQueue.main.async {
                do {
                    let r = try SkillPack.importPack(from: url, into: store)
                    packNoteOk = !r.hasProblems
                    packNote = (r.hasProblems ? "⚠️ 导入完成：" : "✅ 导入完成：") + r.summary
                    packResult = r
                    showPackResult = r.hasProblems
                    // 刷新右侧正在编辑的那条（可能刚被更新）
                    if let s = store.stewardSkills.first(where: { $0.id == selectedId }) { load(s) }
                } catch {
                    packNoteOk = false
                    packNote = "❌ 导入失败：\(error.localizedDescription)"
                }
            }
        }
    }

    /// 归并同名技能：保留启用中 / 常用的那条，空字段从另一条补齐，重复行删掉（含它对应的 .md）
    private func mergeSameNameSkills() {
        let r = StewardSkillDedupe.mergeAll(store: store)
        guard r.groups > 0 else {
            packNoteOk = true
            packNote = "✅ 没有需要合并的同名技能"
            return
        }
        packNoteOk = true
        packNote = "✅ 已合并 \(r.groups) 组同名技能，删除 \(r.removed) 条重复记录"
        if let s = store.stewardSkills.first(where: { $0.id == selectedId }) { load(s) } else { selectedId = 0 }
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                DSPageHeader(subtitle: "对话里走通的流程会自动沉淀成技能，下次直接复用")

                workspaceBar

                Button {
                    selectedId = 0
                    name = ""; whenToUse = ""; summary = ""; steps = ""
                    scope = "general"; tools = StewardTools.defaultTools.joined(separator: ","); template = ""
                    allowLocal = false
                    savedAt = ""; savedIsWarning = false
                } label: {
                    Label("新建技能", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.dsPrimary)

                if store.stewardSkills.isEmpty {
                    EmptyHint(text: "还没有技能。跟总管事聊一套可复用的流程，它会自动建", icon: "square.stack.3d.up")
                        .padding(.top, 6)
                }

                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(store.stewardSkills) { s in
                            HStack(spacing: 10) {
                                DSIconTile(systemName: "square.stack.3d.up",
                                           tint: s.enabled == 1 ? DSColor.primary : DSColor.textTertiary,
                                           soft: s.enabled == 1 ? DSColor.primarySoft : DSColor.divider,
                                           size: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(s.name)
                                            .font(DSFont.bodyStrong)
                                            .foregroundStyle(DSColor.text)
                                            .lineLimit(1)
                                        Text(StewardWorkspace.sourceLabel(s.source))
                                            .font(.system(size: 9))
                                            .foregroundStyle(DSColor.textTertiary)
                                            .padding(.horizontal, 5)
                                            .frame(height: 14)
                                            .background(Capsule().fill(DSColor.divider))
                                        Text(StewardDocs.scopeLabel(s.scope))
                                            .font(.system(size: 9))
                                            .foregroundStyle(DSColor.infoText)
                                            .padding(.horizontal, 5)
                                            .frame(height: 14)
                                            .background(Capsule().fill(DSColor.infoSoft))
                                        if s.allowLocal == 1 {
                                            // 本机执行授权是敏感状态：列表里必须一眼能看出来
                                            Text("可本机")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(DSColor.warningText)
                                                .padding(.horizontal, 5)
                                                .frame(height: 14)
                                                .background(Capsule().fill(DSColor.warningSoft))
                                                .help("已允许该技能调用本机动作：可通过「设置 → 本地 AI 能力」总开关统一关闭")
                                        }
                                        if duplicateCount(s) > 1 {
                                            Text("同名×\(duplicateCount(s))")
                                                .font(.system(size: 9))
                                                .foregroundStyle(DSColor.warningText)
                                                .padding(.horizontal, 5)
                                                .frame(height: 14)
                                                .background(Capsule().fill(DSColor.warningSoft))
                                                .help("库里有多条同名技能（slug 不同），可用顶部「合并同名技能」归并")
                                        }
                                        if s.enabled != 1 {
                                            Text("已停用")
                                                .font(.system(size: 9))
                                                .foregroundStyle(DSColor.textTertiary)
                                                .padding(.horizontal, 5)
                                                .frame(height: 14)
                                                .background(Capsule().fill(DSColor.divider))
                                        }
                                    }
                                    Text(s.whenToUse.isEmpty ? s.summary : "何时用：\(s.whenToUse)")
                                        .font(DSFont.caption)
                                        .foregroundStyle(DSColor.textTertiary)
                                        .lineLimit(1)
                                    HStack(spacing: 4) {
                                        Image(systemName: "bolt.fill").font(.system(size: 8))
                                            .foregroundStyle(StewardTools.knownTools(s).isEmpty ? DSColor.textTertiary : DSColor.accent)
                                        Text(StewardTools.knownTools(s).isEmpty
                                             ? "只读（无动作）"
                                             : "可执行：" + StewardTools.knownTools(s).map { StewardTools.label($0) }.joined(separator: "/"))
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(DSColor.textMuted)
                                            .lineLimit(1)
                                        if !s.template.isEmpty {
                                            Text("· 模板 " + (store.agents.first { $0.slug == s.template }?.name ?? s.template))
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(DSColor.textTertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                                if s.uses > 0 {
                                    Text("用 \(s.uses) 次")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(DSColor.textTertiary)
                                }
                                Button {
                                    runTarget = s
                                } label: {
                                    Image(systemName: "play.circle")
                                        .font(.system(size: 14))
                                        .foregroundStyle(s.enabled == 1 ? DSColor.primary : DSColor.textTertiary)
                                }
                                .buttonStyle(.plain)
                                .disabled(s.enabled != 1)
                                .help("立即运行这个技能")
                                Toggle("", isOn: Binding(
                                    get: { s.enabled == 1 },
                                    set: { store.setSkillEnabled(s.id, $0) }
                                ))
                                .toggleStyle(.switch).labelsHidden().scaleEffect(0.65)
                            }
                            .padding(9)
                            .background(
                                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                    .fill(selectedId == s.id ? DSColor.primarySoft : DSColor.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                    .stroke(selectedId == s.id ? DSColor.primary.opacity(0.45) : DSColor.borderSoft, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { load(s) }
                            .contextMenu {
                                Button("导出为技能包…") { exportSkillPack([s]) }
                                Button(s.enabled == 1 ? "停用" : "启用") { store.setSkillEnabled(s.id, s.enabled != 1) }
                                Button("删除", role: .destructive) {
                                    store.deleteSkill(s.id)
                                    if selectedId == s.id { selectedId = 0 }
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(minWidth: 280)
            .sheet(isPresented: $showPackResult) {
                if let r = packResult {
                    SkillPackResultSheet(result: r)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DSCard(padding: DSPacingCompat.compact) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(selectedId == 0 ? "新建技能" : "编辑技能")
                                    .font(DSFont.h3)
                                    .foregroundStyle(DSColor.text)
                                Spacer(minLength: 0)
                                if !savedAt.isEmpty {
                                    Text(savedAt)
                                        .font(DSFont.caption)
                                        .foregroundStyle(savedIsWarning ? DSColor.warningText : DSColor.successText)
                                }
                                if selectedId != 0 {
                                    Button("删除") {
                                        store.deleteSkill(selectedId)
                                        selectedId = 0
                                        name = ""; whenToUse = ""; summary = ""; steps = ""
                                        scope = "general"; tools = ""; template = ""; allowLocal = false
                                    }
                                    .buttonStyle(.dsSecondary)
                                }
                                Button("保存") { saveSkill() }
                                    .buttonStyle(.dsPrimary)
                                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            FieldLabel(text: "技能名")
                            TextField("例如：发版前巡检三步走", text: $name).wbTextField()

                            FieldLabel(text: "什么时候用")
                            TextField("例如：用户说「准备发版」时", text: $whenToUse).wbTextField()

                            FieldLabel(text: "一句话说明")
                            TextField("可选", text: $summary).wbTextField()

                            FieldLabel(text: "步骤")
                            TextEditor(text: $steps)
                                .font(.system(size: 12.5, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .frame(height: 200)
                                .padding(10)
                                .background(DSColor.surfaceAlt)
                                .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                        .stroke(DSColor.border, lineWidth: 1)
                                )
                            Text("技能会注入总管事的上下文，命中场景时它可以 run_skill 把整套步骤真跑一遍。")
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.textTertiary)
                        }
                    }

                    DSCard(padding: DSPacingCompat.compact) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Text("执行配置").font(DSFont.h3).foregroundStyle(DSColor.text)
                                Spacer(minLength: 0)
                                Button {
                                    if selectedId == 0 {
                                        savedIsWarning = true
                                        savedAt = "请先保存技能"
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { savedAt = "" }
                                    } else if let s = selected {
                                        runTarget = s
                                    }
                                } label: {
                                    Label("立即运行", systemImage: "play.fill")
                                }
                                .buttonStyle(.dsSecondary)
                                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .help(selectedId == 0 ? "先保存技能配置，才能在技能库里手动运行" : "按步骤执行一次，边跑边看轨迹")
                            }

                            FieldLabel(text: "领域")
                            HStack(spacing: 6) {
                                ForEach([("mail", "邮件"), ("ops", "运维"), ("office", "办公"), ("general", "通用")], id: \.0) { item in
                                    Button { scope = item.0 } label: {
                                        Text(item.1)
                                            .font(DSFont.caption)
                                            .foregroundStyle(scope == item.0 ? DSColor.primary : DSColor.textMuted)
                                            .padding(.horizontal, 10)
                                            .frame(height: 26)
                                            .background(Capsule().fill(scope == item.0 ? DSColor.primarySoft : DSColor.surfaceAlt))
                                            .overlay(Capsule().stroke(scope == item.0 ? DSColor.primary.opacity(0.45) : DSColor.borderSoft, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer(minLength: 0)
                            }

                            FieldLabel(text: "可执行动作（白名单）")
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 6)], spacing: 6) {
                                ForEach(StewardTools.all, id: \.kind) { item in
                                    let on = toolSet.contains(item.kind)
                                    Button { toggleTool(item.kind) } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 10))
                                                .foregroundStyle(on ? DSColor.primary : DSColor.textTertiary)
                                            VStack(alignment: .leading, spacing: 0) {
                                                Text(item.name).font(DSFont.caption).foregroundStyle(DSColor.text)
                                                Text(item.kind).font(.system(size: 8.5, design: .monospaced))
                                                    .foregroundStyle(DSColor.textTertiary)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(on ? DSColor.primarySoft : DSColor.surfaceAlt))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(on ? DSColor.primary.opacity(0.4) : DSColor.borderSoft, lineWidth: 1))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(item.desc)
                                }
                            }
                            Text("白名单来自唯一动作目录 StewardTools：只读动作（收信 / 读信 / 巡检 / 跑模板 / 导航 / 测试通知）会自动执行；改工作台数据的写入类操作技能永远碰不到，必须回到对话里点确认；本机写入 / 执行类动作由下方开关单独授权。不勾选任何动作时默认走：收邮件、读邮件、服务器巡检、任务模板；一个动作都没有的技能执行时走「单轮直答」。")
                                .font(.system(size: 10))
                                .foregroundStyle(DSColor.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)

                            Divider().overlay(DSColor.divider)

                            // 本机能力授权：默认关闭。开了才能勾下面的本机动作（还受设置里的总开关约束）。
                            HStack(spacing: 8) {
                                Toggle(isOn: $allowLocal) {
                                    Text("允许本机执行（终端 / Python / 文件写入）")
                                        .font(DSFont.caption)
                                        .foregroundStyle(allowLocal ? DSColor.warningText : DSColor.text)
                                }
                                .toggleStyle(.switch)
                                .help("默认关闭。开启后该技能才能调用本机动作；跑命令 / 写文件会真的改你的电脑")
                                Spacer(minLength: 0)
                            }
                            Text(allowLocal
                                 ? "⚠️ 已开启：该技能跑起来后可以执行命令、跑 Python、改文件（还需设置里「本地 AI 能力」总开关也打开）。只给信任的技能开。"
                                 : "默认关闭：技能碰不到本机。开启并保存后，还要在下面勾选具体允许的本机动作才会生效。")
                                .font(.system(size: 10))
                                .foregroundStyle(allowLocal ? DSColor.warningText : DSColor.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)

                            FieldLabel(text: "本机动作（勾选才会执行）")
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 6)], spacing: 6) {
                                ForEach(localTools, id: \.kind) { item in
                                    let on = toolSet.contains(item.kind)
                                    Button { toggleTool(item.kind) } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 10))
                                                .foregroundStyle(on ? DSColor.warningText : DSColor.textTertiary)
                                            VStack(alignment: .leading, spacing: 0) {
                                                Text(item.name).font(DSFont.caption).foregroundStyle(DSColor.text)
                                                Text(item.kind + (item.auto ? "" : " · 需确认"))
                                                    .font(.system(size: 8.5, design: .monospaced))
                                                    .foregroundStyle(DSColor.textTertiary)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(on ? DSColor.warningSoft : DSColor.surfaceAlt))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(on ? DSColor.warningText.opacity(0.5) : DSColor.borderSoft, lineWidth: 1))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    // 未授权时不能新增本机动作，但允许把已有勾选取消掉
                                    .disabled(!allowLocal && !on)
                                    .opacity(allowLocal || on ? 1 : 0.55)
                                    .help(allowLocal ? item.desc : "先打开上面的「允许本机执行」")
                                }
                            }

                            FieldLabel(text: "绑定任务模板（可选）")
                            Picker("", selection: $template) {
                                Text("不绑定").tag("")
                                ForEach(store.taskTemplateAgents) { ag in
                                    Text("\(ag.name)（\(ag.slug)）").tag(ag.slug)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            Text("绑了模板：跑技能时先取模板的产出（口径和单页入口一致），再按步骤加工。")
                                .font(.system(size: 10))
                                .foregroundStyle(DSColor.textTertiary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
            }
            .frame(minWidth: 460)
        }
        .background(DSColor.bg)
        .sheet(item: $runTarget) { s in
            SkillRunSheet(skill: s).environmentObject(store)
        }
        .onAppear {
            if selectedId == 0, let first = store.stewardSkills.first { load(first) }
        }
    }

    private func load(_ s: StewardSkill) {
        selectedId = s.id
        name = s.name
        whenToUse = s.whenToUse
        summary = s.summary
        steps = s.steps
        scope = s.scope.isEmpty ? "general" : s.scope
        // 归一 hermes / Claude-Code 的工具名（Bash / Read / Write…），只保留目录里认识的 kind；
        // 本机动作保留在 tools 里，是否真正生效由 allowLocal 决定（knownTools 过滤）。
        let knownTools = StewardTools.skillKinds + StewardTools.localKinds
        tools = s.toolList.map { kind in StewardTools.canonicalKind(kind) }
            .filter { kind in knownTools.contains(kind) }
            .joined(separator: ",")
        template = s.template
        allowLocal = s.allowLocal == 1
        savedAt = ""
        savedIsWarning = false
    }

    private func saveSkill() {
        var s = StewardSkill()
        s.id = selectedId
        s.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        s.whenToUse = whenToUse
        s.summary = summary
        s.steps = steps
        s.scope = scope
        s.tools = tools
        s.template = template
        s.allowLocal = allowLocal ? 1 : 0
        s.source = selected?.source ?? "manual"
        s.slug = selected?.slug ?? ""
        let id = store.saveSkill(s, overwriteExec: true)
        selectedId = id
        savedAt = "已保存"
        savedIsWarning = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { savedAt = "" }
    }
}
