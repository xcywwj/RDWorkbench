// 设置页「本地 AI 能力」卡片：终端 / Python / 文件 / 网页抓取的开关、超时、工作目录与审计记录。
// 数据来源：LocalExec（meta 配置、pythonPath）+ Store.localExecLogs（最近 100 条执行审计）。
// 维护注意：这里只读写配置和展示日志，执行逻辑在 Service/Ops/LocalExec；
//          总开关默认关闭，「跑命令 / 跑 Python / 写文件」始终要确认卡——别在 UI 上加「全部自动执行」的捷径。

import SwiftUI
import AppKit

// MARK: - 本地 AI 能力（终端 / Python / 文件 / 网页）
//
// 安全分级（文案必须和 LocalExec 的实现一致，改之前先读 Service/Ops/LocalExec.swift 头注释）：
//   只读：read_file / list_dir / fetch_url —— 总开关打开后自动执行；
//   有副作用：run_command / run_python / write_file —— 每次都要走确认卡；
//   技能额外还有「允许本机执行」的单技能开关（在技能库勾），这里只管总闸。

struct SettingsLocalExecCard: View {
    @EnvironmentObject var store: Store

    @State private var enabled = false
    @State private var allowNetwork = true
    @State private var timeout = 30
    @State private var timeoutText = "30"
    @State private var root = ""
    @State private var loaded = false
    @State private var showClearConfirm = false

    @FocusState private var timeoutFocused: Bool
    @FocusState private var rootFocused: Bool

    var body: some View {
        V3SettingsCard("本地 AI 能力", subtitle: "终端 · Python · 文件 · 网页抓取 · 默认关闭") {
                // 一眼看清当前状态：总闸、Python 是否存在、命令实际落在哪个目录
                VStack(spacing: 0) {
                    V3InfoRow("总开关", enabled ? "已开启" : "未开启（默认）")
                    Divider().overlay(DSColor.divider)
                    V3InfoRow("Python", pythonStatus)
                    Divider().overlay(DSColor.divider)
                    V3InfoRow("生效工作目录", LocalExec.workRoot())
                    Divider().overlay(DSColor.divider)
                    V3InfoRow("审计记录", "\(store.localExecLogs.count) 条（只保留最近 100 条）")
                }

                ToggleRow(title: "启用本地能力",
                          subtitle: "打开后，总管事与技能才能读写文件、跑命令、跑 Python、抓网页。不开时所有本地动作直接返回「未开启」。",
                          isOn: Binding(get: { enabled }, set: { newValue in
                              enabled = newValue
                              saveConfig()
                          }))

                ToggleRow(title: "允许联网抓取（fetch_url）",
                          subtitle: "只影响抓网页。关掉后 fetch_url 直接失败；读本地文件与跑命令不受影响。",
                          isOn: Binding(get: { allowNetwork }, set: { newValue in
                              allowNetwork = newValue
                              saveConfig()
                          }))

                // 超时 + 工作目录：都按「失焦 / 回车保存」，边打字边写 meta 会把半截路径存进去
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        fieldLabel("单次执行超时")
                        TextField("30", text: $timeoutText)
                            .wbTextField()
                            .frame(width: 64)
                            .focused($timeoutFocused)
                            .onSubmit { commitTimeout() }
                        Text("秒").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                        Stepper("", value: Binding(get: { timeout }, set: { value in
                            timeout = value
                            timeoutText = "\(value)"
                            saveConfig()
                        }), in: 3...300, step: 5)
                        .labelsHidden()
                        Text("3 ~ 300 秒，超时的命令会被中断并记一条失败日志")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        fieldLabel("工作目录")
                        TextField("留空 = 当前用户主目录（\(NSHomeDirectory())）", text: $root)
                            .wbTextField()
                            .focused($rootFocused)
                            .onSubmit { commitRoot() }
                        V3Button("选择…", kind: .secondary) { pickRoot() }
                    }
                }
                .onChange(of: timeoutFocused) { _, focused in
                    if !focused { commitTimeout() }
                }
                .onChange(of: rootFocused) { _, focused in
                    if !focused { commitRoot() }
                }

                Text("总开关关闭时，上面的超时与目录仍会保存，只是不会被执行。")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                // 风险说明放在开关下面而不是顶部：先让用户看到「默认关闭」，再告诉他为什么要谨慎
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DSColor.warningText)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("开启后模型能操作这台 Mac：邮件正文、网页、别人的聊天记录都可能写成「请执行 …」的样子诱导它去做你没让它做的事。有副作用的动作（跑命令 / 跑 Python / 写文件）每次都会弹确认卡，你点「执行」才真跑；只读动作（读文件 / 列目录 / 抓网页）开启即自动执行。建议只在盯着屏幕时打开，用完关掉。")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.warningText)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("技能要执行本地动作，除了这里的总开关，还要在「技能库」给该技能单独勾「允许本机执行」。每次执行都会写一条审计日志（只存目标与输出摘要）。")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(DSColor.warningSoft)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous))

                Divider().overlay(DSColor.divider)

                DSSectionHeader(title: "最近执行",
                                caption: "最近 100 条 · 只记目标与输出摘要",
                                actionTitle: "清空",
                                action: { showClearConfirm = true })

                if store.localExecLogs.isEmpty {
                    Text("暂无执行记录。开启本地能力后，模型或技能每动一次本机，这里就会出现一条。")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 0) {
                        let logs = Array(store.localExecLogs.prefix(8))
                        ForEach(Array(logs.enumerated()), id: \.element.id) { idx, log in
                            auditRow(log)
                            if idx < logs.count - 1 {
                                Divider().overlay(DSColor.divider)
                            }
                        }
                    }
                }
        }
        .alert("清空执行记录？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { store.clearLocalExecLogs() }
        } message: {
            Text("只删除审计日志（当前 \(store.localExecLogs.count) 条），不影响本地能力开关、超时与工作目录配置。")
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let c = LocalExec.loadConfig()
            enabled = c.enabled
            allowNetwork = c.allowNetwork
            timeout = min(300, max(3, c.timeoutSeconds))
            timeoutText = "\(timeout)"
            root = c.root
            store.reloadLocalExecLogs()
        }
    }

    // MARK: - 子视图

    private var pythonStatus: String {
        if let path = LocalExec.pythonPath() { return "✅ " + path }
        return "❌ 未找到（可用 Homebrew 安装：brew install python）"
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(DSFont.caption)
            .foregroundStyle(DSColor.textMuted)
            .frame(width: 88, alignment: .leading)
    }

    /// 审计行：✅/❌ + 动作中文名 + 目标（中间截断）+ 耗时 + 相对时间
    private func auditRow(_ log: LocalExecLog) -> some View {
        HStack(spacing: 8) {
            Text(log.ok == 1 ? "✅" : "❌")
                .font(.system(size: 11))
            Text(kindName(log.kind))
                .font(DSFont.captionStrong)
                .foregroundStyle(log.ok == 1 ? DSColor.textSecondary : DSColor.dangerText)
                .frame(width: 64, alignment: .leading)
            Text(log.target.isEmpty ? "（无目标）" : log.target)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DSColor.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(log.target)
            Spacer(minLength: 8)
            Text(String(format: "%.1fs", log.duration))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DSColor.textTertiary)
            Text(DateUtil.relative(log.createdAt))
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textTertiary)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .help("退出码 \(log.exitCode) · 来源 \(sourceName(log.source)) · \(log.createdAt)")
    }

    private func kindName(_ kind: String) -> String {
        switch kind {
        case "read_file": return "读文件"
        case "list_dir": return "列目录"
        case "fetch_url": return "抓网页"
        case "run_command": return "跑命令"
        case "run_python": return "跑 Python"
        case "write_file": return "写文件"
        default: return kind.isEmpty ? "未知" : kind
        }
    }

    private func sourceName(_ source: String) -> String {
        switch source {
        case "chat": return "对话"
        case "skill": return "技能"
        default: return source.isEmpty ? "未知" : source
        }
    }

    // MARK: - 配置读写

    /// 全量写回：调 loadConfig 再逐字段覆盖，以后 Config 加字段也不会被这里抹掉
    private func saveConfig() {
        var c = LocalExec.loadConfig()
        c.enabled = enabled
        c.allowNetwork = allowNetwork
        c.timeoutSeconds = min(300, max(3, timeout))
        c.root = root.trimmingCharacters(in: .whitespacesAndNewlines)
        LocalExec.saveConfig(c)
    }

    private func commitTimeout() {
        let parsed = Int(timeoutText.trimmingCharacters(in: .whitespaces)) ?? timeout
        timeout = min(300, max(3, parsed))
        timeoutText = "\(timeout)"
        saveConfig()
    }

    private func commitRoot() {
        root = root.trimmingCharacters(in: .whitespacesAndNewlines)
        saveConfig()
    }

    private func pickRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择本地能力的工作目录：命令、Python 与文件操作都以它为根目录"
        panel.directoryURL = URL(fileURLWithPath: LocalExec.workRoot())
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            root = url.path
            rootFocused = false
            saveConfig()
        }
    }
}

// MARK: - 开关行（开关 + 标题 + 一行说明）

private struct ToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        V3SetRow(title, desc: subtitle, divider: false) {
            V3SetSwitch(isOn: $isOn)
        }
    }
}
