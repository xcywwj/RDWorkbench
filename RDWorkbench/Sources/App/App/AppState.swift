// 全局状态中心 AppState：解锁 / 锁屏、空闲计时、模块刷新信号、CLI 参数分发。
//
// 分层位置：App 层状态中心，main.swift 注入成 EnvironmentObject 供整个 UI 读取；
// 副作用（Store、空闲计时器、通知调度）都在这里启动，UI 只读状态、调用动作。
// 维护注意：--reset-lock / --modules / --module-preset / --skill-pack-* 的输出被 tests/run-tests.sh 断言；
// 空闲判定只在 lockEnabled && unlocked && idleMinutes > 0 时生效；--xxx-smoke 实现在 App/Smoke/，这里只分发。

import SwiftUI
import AppKit

/// 从邮件 / 任务 / 通知「交给管家」跳转对话时携带的上下文。
/// type 为空表示只预填问题、不带对象上下文（如管家建议）。
struct ChatContext: Equatable {
    let type: String
    let id: Int64
    let label: String
    let prefill: String
}

final class AppState: ObservableObject {
    @Published var unlocked = false
    @Published var hasPassword = false
    @Published var lockEnabled = false
    @Published var idleMinutes: Int = 20
    @Published var assistantPrefill: String?
    /// 模块开关变更的刷新信号（设置页改完 +1，侧栏据此重建）
    @Published var moduleRevision = 0
    /// 跨页面跳转请求（首页卡片 → Hermes 等）；ShellView 消费后清空
    @Published var requestedModule: NavItem?
    /// 确认卡「打开任务」/ 邮件回执等跨页直达：ShellView 切到任务看板后由 ProjectsBoardView 消费并清空
    @Published var pendingOpenTaskId: Int64?
    /// 首页周网格「还有 N 条 →」带入看板的某天筛选（yyyy-MM-dd），看板消费后清空
    @Published var pendingTaskDate: String?
    /// AI 回答里 [标题](workbench://kb/document/<id>) 链接：切到知识库并打开该文档原文
    @Published var pendingKbDocumentId: Int64?
    /// 「交给管家」带入对话的上下文；ChatPageView 消费后清空
    @Published var chatContext: ChatContext?
    let store = Store()

    private var lastActivity = Date()
    private var timer: Timer?
    /// 上次看到的库文件修改时间；外部（Hermes MCP / wops CLI）写库后靠它触发界面刷新
    private var lastDatabaseWrite: Date?
    /// 系统唤醒观察者（普通 GUI 启动才注册）
    private var wakeObserver: NSObjectProtocol?

    init() {
        hasPassword = Security.hasPassword()
        idleMinutes = Security.idleLimitMinutes()
        lockEnabled = Security.lockEnabled()
        // 锁屏默认开启（有解锁口令时）；没设过口令时保持直接进入，避免把入口锁死
        unlocked = !lockEnabled

        // 空闲计时：全局/本地事件都刷新 lastActivity（本地事件不带权限，全局事件覆盖「鼠标在别的 App 上动」）。
        // 15 秒轮询一次而不是精确计时：粒度够用、开销低，锁屏最多延迟 15 秒触发。
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel, .otherMouseDown]) { [weak self] event in
            self?.lastActivity = Date()
            return event
        }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .mouseMoved]) { [weak self] _ in
            DispatchQueue.main.async { self?.lastActivity = Date() }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.checkIdle()
                self?.flushDeferredFeishuCards()
                self?.reloadIfDatabaseChanged()
            }
        }

        // 定时任务（定时收邮件 / 任务日程到期提醒），设置页可管理
        Scheduler.shared.start(store: store)

        // 紧急恢复：忘记解锁口令时，清掉口令并关闭锁屏（只动口令，业务数据不动）
        //   ./研发管理工作台 --reset-lock
        if CommandLine.arguments.contains("--reset-lock") {
            Security.setLockEnabled(false)
            DB.shared.metaSet("pw_hash", "")
            DB.shared.metaSet("pw_salt", "")
            hasPassword = false
            lockEnabled = false
            unlocked = true
            print("RESET_LOCK: 已清除解锁口令并关闭锁屏。重新打开应用后可在设置页设新口令。")
        }

        // 模块开关（产品化：同一套代码裁成不同形态，无需改代码）
        //   --modules                   打印当前形态并退出
        //   --module-preset=邮箱运维版   应用预设（全量版/研发管理版/邮箱运维版/招聘版/个人助理版）
        if CommandLine.arguments.contains("--modules") {
            print("MODULES count=\(ModulePrefs.enabledCount()) names=\(ModulePrefs.enabledNames().joined(separator: "/"))")
            Foundation.exit(0)
        }
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--module-preset=") }) {
            let name = String(arg.dropFirst("--module-preset=".count))
            guard let preset = ModulePrefs.preset(named: name) else {
                print("MODULES error=未知预设，可选：\(ModulePrefs.presets.map(\.name).joined(separator: "/"))")
                Foundation.exit(1)
            }
            ModulePrefs.apply(preset)
            print("MODULES applied=\(preset.name) count=\(ModulePrefs.enabledCount()) names=\(ModulePrefs.enabledNames().joined(separator: "/"))")
            Foundation.exit(0)
        }

        // 技能包（路线2：技能可导出、可分享、可导入到别的机器）
        //   --skill-pack-export=<zip 路径>   导出全部启用技能
        //   --skill-pack-import=<zip 路径>   导入（按 slug 匹配，同名更新）
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--skill-pack-export=") }) {
            let path = String(arg.dropFirst("--skill-pack-export=".count))
            do {
                let count = try SkillPack.exportAll(from: store, to: URL(fileURLWithPath: path))
                print("SKILLPACK export count=\(count) path=\(path)")
                Foundation.exit(0)
            } catch {
                print("SKILLPACK export error=\(error.localizedDescription)")
                Foundation.exit(1)
            }
        }
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--skill-pack-import=") }) {
            let path = String(arg.dropFirst("--skill-pack-import=".count))
            do {
                let result = try SkillPack.importPack(from: URL(fileURLWithPath: path), into: store)
                print("SKILLPACK import added=\(result.added) updated=\(result.updated) skipped=\(result.skipped) rejectedTools=\(result.rejectedTools.count)")
                if !result.errors.isEmpty {
                    print("SKILLPACK import errors=\(result.errors.joined(separator: " | "))")
                }
                Foundation.exit(0)
            } catch {
                print("SKILLPACK import error=\(error.localizedDescription)")
                Foundation.exit(1)
            }
        }

        // 7×24 常驻（LaunchAgent）命令入口：安装 / 卸载 / 查看状态
        //   --resident-status | --resident-install | --resident-uninstall
        if CommandLine.arguments.contains("--resident-status") {
            print("RESIDENT installed=\(ResidentGuard.isInstalled) loaded=\(ResidentGuard.isLoaded)")
            print("RESIDENT status=\(ResidentGuard.statusText())")
            print("RESIDENT plist=\(ResidentGuard.launchAgentURL.path)")
            Foundation.exit(ResidentGuard.isInstalled ? 0 : 1)
        }
        if CommandLine.arguments.contains("--resident-install") {
            do {
                try ResidentGuard.install()
                print("RESIDENT install ok loaded=\(ResidentGuard.isLoaded)")
                Foundation.exit(0)
            } catch {
                print("RESIDENT install error=\(error.localizedDescription)")
                Foundation.exit(1)
            }
        }
        if CommandLine.arguments.contains("--resident-uninstall") {
            ResidentGuard.uninstallAll()
            print("RESIDENT uninstall ok installed=\(ResidentGuard.isInstalled)")
            Foundation.exit(0)
        }

        // 晨报 / 收工（P1）：固定管线见 Service/Briefing/MorningBrief.swift
        //   --morning-brief / --evening-wrap  真跑一次（收信/Git/SSH/AI，落库 + 通知 + 飞书）
        //   --briefing-dry-run                只拼素材，不联网、不调 AI、不落库（验管线用）
        if CommandLine.arguments.contains("--morning-brief") || CommandLine.arguments.contains("--evening-wrap") {
            let mode: BriefingMode = CommandLine.arguments.contains("--morning-brief") ? .morning : .evening
            Task { @MainActor in
                let out = await MorningBrief.run(mode: mode, store: self.store, trigger: "cli")
                print("BRIEFING slug=\(mode.slug) ok=\(out.ok) ai=\(out.usedAI) tokens=\(out.tokens) reportId=\(out.reportId) seconds=\(String(format: "%.1f", out.duration))")
                print("BRIEFING title=\(out.title)")
                print("BRIEFING summary=\(out.summary)")
                if !out.errorText.isEmpty { print("BRIEFING error=\(out.errorText)") }
                Foundation.exit(out.ok ? 0 : 1)
            }
        }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--briefing-resend") }) {
            // 补发库里已有的报告（不重新生成、不调 AI）：用于推送曾经失败后把漏掉的日报补上
            let daysArg = CommandLine.arguments.first { $0.hasPrefix("--briefing-resend=") }
            let days = daysArg.flatMap { Int($0.split(separator: "=").last ?? "") } ?? 3
            Task { @MainActor in
                let lines = await MorningBrief.resend(store: self.store, days: days)
                for l in lines { print("RESEND \(l)") }
                Foundation.exit(0)
            }
        }
        if CommandLine.arguments.contains("--briefing-dry-run") {
            Task { @MainActor in
                let out = await MorningBrief.run(mode: .morning, store: self.store, trigger: "cli", dryRun: true)
                print("BRIEFING_DRY chars=\(out.material.count) summary=\(out.summary)")
                print("----- material -----")
                print(out.material)
                Foundation.exit(0)
            }
        }

        // 无 UI 自检入口：每个开关对应 App/Smoke/ 里的一个 extension AppState 方法，跑完自己 exit。
        // 这里只做分发——断言与日志格式都写在实现里，别把实现塞回 AppState。
        if CommandLine.arguments.contains("--smoke") { runSmokeCheck() }
        if CommandLine.arguments.contains("--ai-smoke") { runAISmoke() }
        if CommandLine.arguments.contains("--mail-smoke") { runMailSmoke() }
        if CommandLine.arguments.contains("--mail-ai-smoke") { runMailAISmoke() }
        if CommandLine.arguments.contains("--mail-mime-smoke") { runMailMimeSmoke() }
        if CommandLine.arguments.contains("--mail-net-smoke") { runMailNetSmoke() }
        if CommandLine.arguments.contains("--mail-proto-smoke") { runMailProtocolSmoke() }
        if CommandLine.arguments.contains("--mail-sync-now") { runMailSyncNow() }
        if CommandLine.arguments.contains("--mail-resync") { runMailResync() }
        if CommandLine.arguments.contains("--ops-smoke") { runOpsSmoke() }
        if CommandLine.arguments.contains("--git-local-smoke") { runGitLocalSmoke() }
        if CommandLine.arguments.contains("--org-smoke") { runOrgSmoke() }
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--git-commit-msg-smoke=") }) {
            runGitCommitMessageSmoke(path: String(arg.dropFirst("--git-commit-msg-smoke=".count)))
        }
        if CommandLine.arguments.contains("--local-exec-smoke") { runLocalExecSmoke() }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--sftp-smoke") }) { runSFTPSmoke() }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--chief-smoke") }) { runChiefSmoke() }
        if CommandLine.arguments.contains("--skill-smoke") { runSkillSmoke() }
        // 简历批量导入自检：分析 → 建档 → 存附件（会写当前数据目录；验收时用 CFFIXED_USER_HOME 隔离）
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--resume-batch-smoke=") }) {
            runResumeBatchSmoke(path: String(arg.dropFirst("--resume-batch-smoke=".count)))
        }
        // 备份自检：导出 → 解包 → 校验（只读，不动现有数据）--backup-export=/path/xx.zip
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--backup-export=") }) {
            runBackupExport(String(arg.dropFirst("--backup-export=".count)))
        }
        // Git 摘要自检：读缓存汇总提交与任务匹配（只读）--git-digest
        if CommandLine.arguments.contains("--git-digest") { runGitDigest() }
        // 会话自检：迁移/新建/存取/搜索/删除（会清理自建数据）--chat-smoke
        if CommandLine.arguments.contains("--chat-smoke") { runChatSmoke() }
        // 飞书通道自检：凭证 → token → endpoint → 长连接收帧（不处理业务）--feishu-smoke[=appId:secret]
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--feishu-smoke") }) { runFeishuSmoke() }
        // 飞书回声自检：连上长连接后等你发消息，原样回复并打印飞书 API 结果
        // --feishu-echo  （加 = 可临时写凭证：--feishu-echo=appId:secret）
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--feishu-echo") }) { runFeishuEcho() }
        // 飞书确认卡自检（多端确认：入队 → 卡片结构 → 回调解析 → 执行/忽略 → 幂等 → 清理）
        // 不联网；会真的建一条测试任务再删掉
        if CommandLine.arguments.contains("--feishu-confirm-smoke") {
            Task { @MainActor in
                let ok = await FeishuService.shared.confirmSmoke(store: self.store)
                Foundation.exit(ok ? 0 : 1)
            }
        }
        // 真人验收：从运行中的应用真发一张确认卡到用户飞书（不退出，保持长连接收按钮回调）
        if CommandLine.arguments.contains("--feishu-confirm-live") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_500_000_000)   // 等长连接就绪
                _ = await FeishuService.shared.sendLiveConfirmCard(store: self.store)
            }
        }
        // 邮件值守自检（v2.0，离线不联网）：解析容错 → 分级 → 自动落库 → 待确认 → 幂等 → 撤销 → 清理
        if CommandLine.arguments.contains("--autopilot-smoke") {
            Task { @MainActor in
                let ok = await MailAutopilot.smoke(store: self.store)
                Foundation.exit(ok ? 0 : 1)
            }
        }
        // 手动跑一轮值守（真实模型，会产生 token）：--autopilot-now
        if CommandLine.arguments.contains("--autopilot-now") {
            Task { @MainActor in
                let r = await MailAutopilot.run(store: self.store, trigger: "cli")
                print("AUTOPILOT_NOW id=\(r.id) status=\(r.status) \(r.oneLine) summary=\(r.summary)")
                Foundation.exit(r.status == "failed" ? 1 : 0)
            }
        }
        // 验收/补跑：重扫最近 N 封收件箱邮件（会清掉这些邮件的值守标记）--autopilot-scan=N
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--autopilot-scan=") }) {
            let n = max(1, min(Int(arg.dropFirst("--autopilot-scan=".count)) ?? 3, 30))
            Task { @MainActor in
                let rows = DB.shared.query("SELECT id FROM mails WHERE folder='收件箱' ORDER BY id DESC LIMIT \(n)")
                let ids = rows.compactMap { Int64($0["id"] ?? "") }
                for id in ids { DB.shared.run("UPDATE mails SET autopilot_at='' WHERE id=?", [id]) }
                if let minId = ids.min(), minId > 0 { self.store.setAutopilotCursor(minId - 1) }
                let r = await MailAutopilot.run(store: self.store, trigger: "cli", limit: n)
                print("AUTOPILOT_SCAN n=\(n) status=\(r.status) \(r.oneLine) summary=\(r.summary)")
                Foundation.exit(r.status == "failed" ? 1 : 0)
            }
        }
        // 启动时若已配置并启用，自动建立飞书长连接（冒烟模式除外，避免占连接名额）
        if !CommandLine.arguments.contains("--feishu-smoke")
            && !CommandLine.arguments.contains("--feishu-confirm-smoke")
            && !CommandLine.arguments.contains("--autopilot-smoke")
            && !CommandLine.arguments.contains(where: { $0.hasPrefix("--feishu-echo") }) {
            Task { @MainActor in
                FeishuService.shared.startIfEnabled(store: self.store)
            }
        }

        // 7×24 常驻：普通 GUI 启动才启用（命令行/自检进程不持断言、不注册唤醒观察）
        if !Self.isCLIInvocation {
            PowerGuard.shared.startIfEnabled()
            installWakeRecovery()
        }
    }

    /// 命令行/自检进程：带 -- 参数启动时不做常驻相关初始化
    private static var isCLIInvocation: Bool {
        CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") })
    }

    /// 系统唤醒后补跑：定时任务立刻检查一次到期项，飞书主动重建长连接。
    /// 延迟 3 秒给网络栈恢复；迟一点也没关系，30 秒 tick 还会兜底。
    private func installWakeRecovery() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    Scheduler.shared.tick()
                    Task { @MainActor in
                        FeishuService.shared.forceReconnect(reason: "系统唤醒")
                    }
                }
            }
    }

    /// 夜间静默结束时补发夜里攒下的飞书确认卡（内部 120 秒节流，15 秒定时器调用不会打爆）
    private func flushDeferredFeishuCards() {
        guard !Self.isCLIInvocation else { return }
        Task { @MainActor in FeishuService.shared.flushDeferredCards() }
    }

    /// 外部进程（Hermes MCP / wops CLI）改库后界面不会收到通知；比对文件 mtime 后整体 reload。
    /// 自己的写入也会改 mtime，最多多刷一次，幂等；CLI 自检进程不参与。
    private func reloadIfDatabaseChanged() {
        guard !Self.isCLIInvocation else { return }
        let path = DB.shared.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attrs[.modificationDate] as? Date else { return }
        if let last = lastDatabaseWrite, modified <= last { return }
        let isFirstProbe = lastDatabaseWrite == nil
        lastDatabaseWrite = modified
        guard !isFirstProbe else { return }
        store.reload()
    }

    func checkIdle() {
        // 只有开启锁屏保护时才做闲置判断；idleMinutes == 0 表示永不自动锁
        guard lockEnabled, unlocked, idleMinutes > 0 else { return }
        if Date().timeIntervalSince(lastActivity) > Double(idleMinutes) * 60 {
            unlocked = false
        }
    }

    func touch() { lastActivity = Date() }

    func lock() {
        guard lockEnabled else { return }
        unlocked = false
    }

    /// 开关锁屏。返回 false 表示操作未生效（例如还没设置解锁密码）。
    @discardableResult
    func setLockEnabled(_ on: Bool) -> Bool {
        if on && !hasPassword { return false }
        Security.setLockEnabled(on)
        lockEnabled = on
        if !on { unlocked = true }
        else { lastActivity = Date() }
        return true
    }

    func unlock(password: String) -> Bool {
        guard Security.verify(password: password) else { return false }
        unlocked = true
        lastActivity = Date()
        return true
    }

    func setIdleMinutes(_ m: Int) {
        Security.setIdleLimitMinutes(m)
        idleMinutes = m
    }
}
