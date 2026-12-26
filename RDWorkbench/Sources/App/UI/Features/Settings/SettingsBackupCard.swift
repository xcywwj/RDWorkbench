import SwiftUI
import AppKit
import UniformTypeIdentifiers

// 设置页「备份与恢复」卡片：换机迁移时把整库数据 + 简历原件 + 总管事工作区打成一个 zip 带走。
// 数据来源：BackupService（导出 / 解包校验 / 还原）与 Store 的计数；选文件走 AppKit 的 NSSavePanel / NSOpenPanel。
// 维护注意：导入是「先解包校验 → 弹确认 → 再覆盖」的两段式，覆盖前还会自动留一份回滚备份；
//          别把校验和写入合成一步，否则用户选错包就再也回不来。导出/导入都在后台队列跑，
//          只有 UI 状态回主线程更新。

// MARK: - 备份与恢复（换机迁移）
//
// 打包内容与说明见 BackupService.swift 顶部注释。
// 流程：导出 = 选位置 → 打 zip；导入 = 选包 → 解包校验 → 确认（自动留回滚备份）→ 覆盖 → 重启生效。

struct BackupCard: View {
    @EnvironmentObject var store: Store

    @State private var busy = false
    @State private var message = ""
    @State private var messageOk = true
    /// 确认导入前暂存：(zip 路径, 解包目录, 包内统计)
    @State private var pendingRestore: (URL, URL, BackupService.Counts)?
    @State private var showRestoreConfirm = false

    var body: some View {
        V3SettingsCard("备份与恢复", subtitle: "本机数据 · Git 仓库配置、SSH 服务器与缓存") {
                VStack(spacing: 0) {
                    ForEach(Array(BackupService.Counts.current(store: store).manifest.enumerated()), id: \.offset) { idx, row in
                        V3InfoRow(row.0, row.1)
                        if idx < 7 { Divider().overlay(DSColor.divider) }
                    }
                }

                Text("业务数据（项目、任务、邮件、简历、AI 配置）在服务端，由服务端备份脚本定时导出。本机备份只含 Git 仓库配置、SSH 服务器、本机缓存与设置，换机时用于恢复本机环境。")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        V3Button("导出备份…", systemName: "square.and.arrow.up", kind: .primary) { exportBackup() }
                            .disabled(busy)
                    }

                    V3Button("导入备份…", systemName: "square.and.arrow.down", kind: .secondary) { importBackup() }
                        .disabled(busy)

                    Spacer(minLength: 0)
                }

                if !message.isEmpty {
                    Text(message)
                        .font(DSFont.caption)
                        .foregroundStyle(messageOk ? DSColor.successText : DSColor.dangerText)
                        .fixedSize(horizontal: false, vertical: true)
                }
        }
        .alert("确认导入？", isPresented: $showRestoreConfirm) {
            Button("取消", role: .cancel) { cleanupPending() }
            Button("导入并重启", role: .destructive) { doRestore() }
        } message: {
            if let p = pendingRestore {
                Text("""
                导入包包含：项目 \(p.2.projects)、任务 \(p.2.tasks)、成员 \(p.2.members)、邮件 \(p.2.mails)、技能 \(p.2.skills)、会话 \(p.2.chatMessages) 条、简历附件 \(p.2.resumeFiles) 个。
                将替换当前全部数据；替换前会自动在应用数据目录留一份回滚备份。
                """)
            }
        }
    }

    // MARK: 导出

    private func exportBackup() {
        message = ""
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "研发管理工作台-备份-\(DateUtil.today())"
        panel.canCreateDirectories = true
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            busy = true
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let counts = try BackupService.export(to: url, store: store)
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    let size = (attrs?[.size] as? Int64) ?? 0
                    let mb = Double(size) / 1_048_576
                    DispatchQueue.main.async {
                        busy = false
                        messageOk = true
                        message = "✅ 已导出：\(url.lastPathComponent)（\(String(format: "%.1f", mb)) MB，\(counts.tasks) 个任务 / \(counts.mails) 封邮件 / \(counts.skills) 个技能…）"
                    }
                } catch {
                    DispatchQueue.main.async {
                        busy = false
                        messageOk = false
                        message = "❌ 导出失败：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    // MARK: 导入

    private func importBackup() {
        message = ""
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = "选择备份包"
        panel.message = "选择本应用导出的备份 zip 包"
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            busy = true
            DispatchQueue.global(qos: .userInitiated).async {
                let outDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("wb-restore-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
                do {
                    let counts = try BackupService.inspect(url, outDir: outDir)
                    DispatchQueue.main.async {
                        busy = false
                        pendingRestore = (url, outDir, counts)
                        showRestoreConfirm = true
                    }
                } catch {
                    try? FileManager.default.removeItem(at: outDir)
                    DispatchQueue.main.async {
                        busy = false
                        messageOk = false
                        message = "❌ \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func doRestore() {
        guard let p = pendingRestore else { return }
        busy = true
        do {
            try BackupService.restore(from: p.1)
            cleanupPending()
            busy = false
            messageOk = true
            message = "✅ 导入完成，1 秒后自动退出；重新打开应用即生效。回滚备份在数据库目录的 rollback- 目录里。"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { NSApp.terminate(nil) }
        } catch {
            busy = false
            cleanupPending()
            messageOk = false
            message = "❌ 导入失败：\(error.localizedDescription)（当前数据未受影响）"
        }
    }

    private func cleanupPending() {
        if let p = pendingRestore {
            try? FileManager.default.removeItem(at: p.1)
        }
        pendingRestore = nil
    }
}
