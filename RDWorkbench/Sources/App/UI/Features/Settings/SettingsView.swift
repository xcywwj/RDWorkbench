import SwiftUI
import UserNotifications
import UniformTypeIdentifiers

// 设置页：v3「Atmosphere」布局 —— status-rail（仅 lead 胶囊「设置」）+ 左侧分类玻璃面板 + 右侧设置行玻璃面板。
// 视觉对照 /tmp/v3_pages/settings.html：`.panel > .settings > .set-row`（左标题/说明，右控件）。
// 数据来源：AppState（锁屏/口令状态）、Store（各类数据量）、Notifier / ModulePrefs / Scheduler 等单例。
// 维护注意：重业务卡片（备份、飞书、语音权限）已拆到同目录的 Settings*Card.swift；
//          本文件只留「分类骨架 + 每个分类下挂哪些卡片」。
//          新增设置项时：能归入既有分类就插进去；确实开新领域才加 SettingsSection case
//          （同时补 title / icon / subtitle 三处 switch，编译器会提示漏项）。

/// 设置页左侧分类。卡片多的页面用左右分栏，避免一整页长滚动找不到东西。
enum SettingsSection: String, CaseIterable, Identifiable {
    case security       // 安全与锁屏
    case appearance     // 模块与形态
    case notification   // 通知与提醒
    case schedule       // 定时任务与值守
    case data           // 数据与备份
    case integrations   // 外部集成
    case server         // 服务端连接
    case about          // 关于

    var id: String { rawValue }

    var title: String {
        switch self {
        case .security:     return "安全与锁屏"
        case .appearance:   return "模块与形态"
        case .notification: return "通知与提醒"
        case .schedule:     return "定时任务"
        case .data:         return "数据与备份"
        case .integrations: return "外部集成"
        case .server:       return "服务端连接"
        case .about:        return "关于"
        }
    }

    var icon: String {
        switch self {
        case .security:     return "lock.shield"
        case .appearance:   return "square.grid.2x2"
        case .notification: return "bell"
        case .schedule:     return "clock.arrow.circlepath"
        case .data:         return "externaldrive"
        case .integrations: return "link"
        case .server:       return "network"
        case .about:        return "info.circle"
        }
    }

    /// 侧栏第二行小字：一句话说清这个分类里有什么（现在作为 hover 提示）
    var subtitle: String {
        switch self {
        case .security:     return "解锁密码、锁屏保护"
        case .appearance:   return "侧栏模块开关、形态预设"
        case .notification: return "系统通知、夜间静默、工作时段"
        case .schedule:     return "晨报/收工、邮件值守、免打扰"
        case .data:         return "在线数据概览"
        case .integrations: return "飞书、AI 能力、团队成员"
        case .server:       return "在线工作台登录与状态"
        case .about:        return "版本与运行信息"
        }
    }
}

extension SettingsSection {
    /// 截图/验收用：--open-settings-server 直接落到服务端连接，--open-settings-integrations 落到外部集成。
    static var initialFromArgs: SettingsSection {
        if CommandLine.arguments.contains("--open-settings-server") { return .server }
        if CommandLine.arguments.contains("--open-settings-integrations") { return .integrations }
        return .notification
    }
}

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession

    /// 当前选中的分类；默认落在「通知与提醒」（最常改的就是推送相关）
    @State private var section: SettingsSection = SettingsSection.initialFromArgs

    @State private var oldPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var pwMessage = ""
    @State private var idleChoices: [Int] = [5, 10, 20, 30, 60, 0]
    @State private var idle: Int = 20
    @State private var lockMessage = ""
    @State private var showClearConfirm = false
    @State private var notifyEnabled = Notifier.enabledPref
    @State private var notifyMessage = ""
    @State private var notifyAuthText = ""
    // 夜间静默（22:00–08:00 默认）：只抑制推送，邮件/值守/报告照常落库
    @State private var quietEnabled = QuietHours.isEnabled
    @State private var quietStart = QuietHours.startText
    @State private var quietEnd = QuietHours.endText
    @State private var quietMessage = ""
    // 工作时段（默认 09:00–18:00）：只在区间内检测与推送晨报/收工
    @State private var workStart = MorningBrief.workStartText
    @State private var workEnd = MorningBrief.workEndText
    @State private var workMessage = ""
    @State private var runningScheduleId: Int64 = 0
    @State private var moduleMessage = ""

    var body: some View {
        V3Page(scroll: false) {
            V3StatusRail {
                V3LeadPill("设置")
                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: V3Metric.gap) {
                sectionSidebar
                contentPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { idle = app.idleMinutes }
        .onDisappear {
            // 设置页改动后自动写回服务端（本地 meta 仍是缓存，服务端为真源）
            Task { await remote.pushSettings() }
        }
        .task {
            let st = await Notifier.currentState()
            updateNotifyAuthText(st)
        }
        .onChange(of: notifyEnabled) { on in
            notifyMessage = ""
            if on {
                Notifier.requestAuth { granted in
                    if granted {
                        Notifier.setEnabledPref(true)
                        notifyMessage = ""
                    } else {
                        notifyEnabled = false
                        Notifier.setEnabledPref(false)
                        notifyMessage = "macOS 通知权限被拒绝：请到 系统设置 → 通知 → 研发管理工作台 打开允许"
                    }
                    Task {
                        let st = await Notifier.currentState()
                        updateNotifyAuthText(st)
                    }
                }
            } else {
                Notifier.setEnabledPref(false)
            }
        }
        .onChange(of: quietEnabled) { on in
            QuietHours.setEnabled(on)
            quietMessage = on ? "已开启夜间静默" : "已关闭夜间静默"
        }
        .alert("清空示例数据？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) { }
            Button("确认清空", role: .destructive) { clearDemo() }
        } message: {
            Text("将删除所有名称以「示例·」开头的项目、成员、任务、日程、汇报与会议记录，你自己录入的数据不受影响。")
        }
    }

    // MARK: 左侧分类导航（v3 玻璃面板）

    private var sectionSidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsSection.allCases) { item in
                Button {
                    section = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(section == item ? V3Color.brand : V3Color.text3)
                            .frame(width: 17)
                        Text(item.title)
                            .font(.system(size: 13, weight: section == item ? .semibold : .regular))
                            .foregroundStyle(section == item ? V3Color.brand : V3Color.text2)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .fill(section == item ? V3Color.brandSoft : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.subtitle)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: 200, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .v3Glass()
    }

    // MARK: 右侧内容区

    private var contentPane: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: V3Metric.gap) {
                sectionContent
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 按分类挂卡片。重业务卡片仍在同目录的 Settings*Card.swift 里，这里只决定「放哪」。
    @ViewBuilder
    private var sectionContent: some View {
        switch section {
        case .security:
            passwordCard
            lockCard

        case .appearance:
            modulesCard

        case .notification:
            notificationCard
            ResidentCard()

        case .schedule:
            scheduleCard
            AutopilotCard()
            VoicePermissionCard()

        case .data:
            localDataCard
            BackupCard()

        case .integrations:
            AIServerConfigCard()
            KbEmbeddingConfigCard()
            FeishuServerConfigCard()
            SettingsLocalExecCard()
            MembersView()

        case .server:
            SettingsServerCard()

        case .about:
            aboutCard
        }
    }

    // MARK: - 解锁密码

    private var passwordCard: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader(app.hasPassword ? "解锁密码" : "设置解锁密码",
                              subtitle: app.hasPassword ? "PBKDF2 派生，不存明文" : "开启锁屏保护前需要先设置")
                VStack(alignment: .leading, spacing: 12) {
                    Text("口令使用 PBKDF2-HMAC-SHA256 加随机盐迭代 12 万次派生，数据库中只保存派生值与盐，不保存明文。")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 10) {
                        if app.hasPassword {
                            SecureField("当前密码", text: $oldPassword).wbTextField()
                        }
                        SecureField("新密码（≥6 位）", text: $newPassword).wbTextField()
                        SecureField("确认新密码", text: $confirmPassword).wbTextField()
                    }
                    .frame(maxWidth: 420)
                    HStack(spacing: 10) {
                        V3Button("修改密码", kind: .primary) { changePassword() }
                        if !pwMessage.isEmpty {
                            HStack(spacing: 5) {
                                Image(systemName: pwMessage.hasPrefix("✅") ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .font(.system(size: 11))
                                Text(pwMessage.replacingOccurrences(of: "✅ ", with: "").replacingOccurrences(of: "❌ ", with: ""))
                                    .font(V3Font.caption)
                            }
                            .foregroundStyle(pwMessage.hasPrefix("✅") ? V3Color.success : V3Color.danger)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 18)
            }
        }
    }

    // MARK: - 锁屏保护

    private var lockCard: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader("锁屏保护", subtitle: "默认开启：设过口令即启动即锁（可关闭）")
                VStack(alignment: .leading, spacing: 0) {
                    V3SetRow("启用锁屏保护",
                             desc: app.lockEnabled
                                ? "已开启：启动时要求输入密码，闲置超时会自动锁定"
                                : "已关闭：启动直接进入工作台，不会出现锁屏页",
                             note: lockMessage.isEmpty ? nil : lockMessage,
                             noteOK: false) {
                        V3SetSwitch(isOn: Binding(get: { app.lockEnabled }, set: { on in
                            if app.setLockEnabled(on) {
                                lockMessage = ""
                            } else {
                                lockMessage = "请先在上方设置解锁密码，再开启锁屏保护"
                            }
                        }))
                    }
                    V3SetRow("闲置多久后自动锁定",
                             desc: "启用锁屏保护后，闲置达到该时长会自动锁定",
                             divider: false) {
                        HStack(spacing: 10) {
                            Picker("", selection: $idle) {
                                ForEach(idleChoices, id: \.self) { m in
                                    Text(m == 0 ? "永不自动锁定" : "\(m) 分钟").tag(m)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu).frame(width: 150)
                            .onChange(of: idle) { newValue in app.setIdleMinutes(newValue) }
                            .disabled(!app.lockEnabled)
                            V3Button("立即锁定", kind: .secondary) { app.lock() }
                                .disabled(!app.lockEnabled)
                        }
                        .opacity(app.lockEnabled ? 1 : 0.5)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
        }
    }

    // MARK: - 模块与形态

    private var modulesCard: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader("模块与形态", subtitle: "关掉的模块从侧栏隐藏，数据保留，随时再打开")
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        ForEach(ModulePrefs.presets, id: \.name) { preset in
                            V3Button(preset.name, kind: .secondary) {
                                ModulePrefs.apply(preset)
                                app.moduleRevision += 1
                                moduleMessage = "✅ 已切换为「\(preset.name)」：\(preset.summary)"
                            }
                            .help(preset.summary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 14)
                    .padding(.bottom, 12)
                    Rectangle().fill(V3Color.line).frame(height: 1)
                    ForEach(Array(ModulePrefs.switchable.enumerated()), id: \.offset) { idx, item in
                        V3SetRow(item.title, desc: item.hint,
                                 divider: idx < ModulePrefs.switchable.count - 1) {
                            V3SetSwitch(isOn: Binding(
                                get: { ModulePrefs.isEnabled(item) },
                                set: { on in
                                    ModulePrefs.setEnabled(item, on)
                                    app.moduleRevision += 1
                                    moduleMessage = on ? "✅ 已开启「\(item.title)」"
                                                       : "✅ 已隐藏「\(item.title)」（数据保留）"
                                }))
                        }
                    }
                    if !moduleMessage.isEmpty {
                        Text(moduleMessage)
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.success)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                    Text("首页与设置始终可用；总管事不受影响，仍能读写全部数据。")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
    }

    // MARK: - 系统通知

    private var notificationCard: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3SetRow("启用系统通知",
                         desc: "新邮件、任务到期、日程开始等事件会弹 macOS 通知，点击通知自动打开对应模块",
                         note: notifyMessage.isEmpty ? (notifyAuthText.isEmpty ? nil : notifyAuthText) : notifyMessage,
                         noteOK: notifyMessage.isEmpty && !notifyAuthText.hasPrefix("❌")) {
                    V3SetSwitch(isOn: $notifyEnabled)
                }

                V3SetRow("夜间静默",
                         desc: "静默时段内不弹系统通知、不发飞书提醒；邮件 / 值守 / 报告照常落库，夜里攒下的值守确认卡在静默结束后补发",
                         note: quietMessage.isEmpty ? nil : quietMessage) {
                    HStack(spacing: 8) {
                        V3SetSwitch(isOn: $quietEnabled)
                        V3SettingTimeField(text: $quietStart, enabled: quietEnabled, onCommit: saveQuiet)
                        Text("–").font(V3Font.caption).foregroundStyle(V3Color.text3)
                        V3SettingTimeField(text: $quietEnd, enabled: quietEnabled, onCommit: saveQuiet)
                        V3Button("保存", kind: .secondary) { saveQuiet() }
                            .disabled(!quietEnabled)
                    }
                }

                V3SetRow("工作时段",
                         desc: "只在这段时间内检测和推送晨报/收工；下班后、上班前都不打扰。跨天可填 22:00–06:00",
                         note: workMessage.isEmpty ? nil : workMessage) {
                    HStack(spacing: 8) {
                        V3SettingTimeField(text: $workStart, onCommit: saveWorkWindow)
                        Text("–").font(V3Font.caption).foregroundStyle(V3Color.text3)
                        V3SettingTimeField(text: $workEnd, onCommit: saveWorkWindow)
                        V3Button("保存", kind: .secondary) { saveWorkWindow() }
                    }
                }

                V3SetRow("仅工作日推送晨报/收工",
                         desc: "周六、周日不自动生成也不推送到飞书；手动「一键生成」和命令行不受影响，周末想补一份随时可以") {
                    V3SetSwitch(isOn: Binding(
                        get: { MorningBrief.weekdaysOnly },
                        set: { MorningBrief.setWeekdaysOnly($0) }))
                }

                V3SetRow("通知权限与测试",
                         desc: "请求系统通知授权、打开系统通知设置或发送一条测试通知",
                         divider: false) {
                    HStack(spacing: 8) {
                        V3Button("请求权限", kind: .secondary) {
                            Notifier.requestAuth { granted in
                                Task {
                                    let st = await Notifier.currentState()
                                    updateNotifyAuthText(st)
                                    if !granted {
                                        notifyMessage = "通知权限未授予，点「打开系统设置」手动开启"
                                    }
                                }
                            }
                        }
                        V3Button("打开系统设置", kind: .secondary) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        V3Button("发送测试通知", kind: .secondary) {
                            Notifier.post(title: "测试通知", body: "通知链路正常！新邮件、任务到期都会这样提醒",
                                          route: "settings", force: true)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
    }

    // MARK: - 定时任务

    private var scheduleCard: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader("定时任务", subtitle: "任务串行执行（同一时刻只跑一个）· 晨报/收工每天各一次")
                VStack(alignment: .leading, spacing: 0) {
                    if store.schedules.isEmpty {
                        V3EmptyHint(text: "暂无定时任务")
                            .padding(.top, 14)
                    }
                    ForEach(Array(store.schedules.enumerated()), id: \.element.id) { idx, s in
                        if remote.onlineMode && Scheduler.cloudSchedules.contains(s.slug) {
                            HStack(spacing: 10) {
                                Image(systemName: s.icon)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(V3Color.text3)
                                    .frame(width: 30, height: 30)
                                    .background(V3Color.neutralBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                Text(s.name)
                                    .font(V3Font.labelStrong)
                                    .foregroundStyle(V3Color.text)
                                Spacer(minLength: 8)
                                V3Tag("云端运行", tone: .brand)
                            }
                            .padding(.vertical, 14)
                        } else {
                            scheduleRow(s)
                        }
                        if idx < store.schedules.count - 1 {
                            Rectangle().fill(V3Color.line).frame(height: 1)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 10)
            }
        }
    }

    // MARK: - 本地数据

    private var localDataCard: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader("服务端数据", subtitle: "由服务端统一保存，三端共享")
                VStack(spacing: 0) {
                    infoRow("服务端地址", remote.baseURL)
                    dividerLine
                    infoRow("项目", "\(store.projects.count) 条")
                    dividerLine
                    infoRow("任务", "\(store.tasks.count) 条")
                    dividerLine
                    infoRow("成员", "\(store.members.count) 条")
                    dividerLine
                    infoRow("汇报 / 会议 / 日程", "\(store.reports.count) / \(store.meetings.count) / \(store.events.count) 条")
                    dividerLine
                    infoRow("Git 仓库", "\(store.repos.count) 个")
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                HStack(spacing: 10) {
                    V3Button("打开服务端控制台", kind: .secondary) {
                        if let url = URL(string: remote.baseURL) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Spacer(minLength: 0)
                    V3Button("清空示例数据", kind: .secondary) { showClearConfirm = true }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 18)
            }
        }
    }

    // MARK: - 关于

    private var aboutCard: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader("关于", subtitle: "v2.1 · 内部自用版")
                VStack(alignment: .leading, spacing: 8) {
                    Text("研发管理工作台 · 三端客户端")
                        .font(V3Font.bodyStrong)
                        .foregroundStyle(V3Color.text)
                    Text("原生 SwiftUI 客户端 + Java 服务端：项目、任务、邮件、简历等数据统一保存在服务端，三端共享；Git 与 SSH 在本机执行。")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 18)
            }
        }
    }

    // MARK: 定时任务与通知

    private var dividerLine: some View {
        Rectangle().fill(V3Color.line).frame(height: 1)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .frame(width: 168, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(V3Color.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 8)
    }

    /// 保存夜间静默时段：两个时间都合法才落库
    private func saveQuiet() {
        let okStart = QuietHours.setStart(quietStart)
        let okEnd = QuietHours.setEnd(quietEnd)
        if okStart && okEnd {
            quietStart = QuietHours.startText
            quietEnd = QuietHours.endText
            quietMessage = "已保存：\(QuietHours.windowText)"
        } else {
            quietMessage = "时间格式要像 22:00（00:00–23:59）"
        }
    }

    /// 保存工作时段：两个时间都合法且不相同才落库
    private func saveWorkWindow() {
        let okStart = MorningBrief.setWorkStart(workStart)
        let okEnd = MorningBrief.setWorkEnd(workEnd)
        if okStart && okEnd {
            workStart = MorningBrief.workStartText
            workEnd = MorningBrief.workEndText
            workMessage = "已保存：只在 \(MorningBrief.workWindowText) 内检测与推送"
        } else {
            workMessage = "时间格式要像 09:00（00:00–23:59）"
        }
    }

    private func updateNotifyAuthText(_ st: UNAuthorizationStatus) {
        switch st {
        case .authorized: notifyAuthText = "已获得 macOS 通知权限"
        case .denied:
            // 权限被拒是真正的问题，优先展示，别被"通知已关闭"盖住
            notifyAuthText = "❌ 通知权限已被系统拒绝（之前点过不允许）——点下方「打开系统设置」→ 通知 → 找到本应用打开允许，回来再开开关"
        case .notDetermined:
            notifyAuthText = "尚未请求通知权限，打开上方开关后会向系统申请"
        case .provisional: notifyAuthText = "已获得静默通知权限"
        default: notifyAuthText = ""
        }
        if !Notifier.enabledPref && st == .authorized { notifyAuthText = "通知已关闭" }
    }

    private func scheduleRow(_ s: ScheduleItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: s.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(s.enabled == 1 ? V3Color.brand : V3Color.text3)
                    .frame(width: 30, height: 30)
                    .background(s.enabled == 1 ? V3Color.brandSoft : V3Color.neutralBg,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name)
                        .font(V3Font.labelStrong)
                        .foregroundStyle(V3Color.text)
                    Text(s.detail)
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let mode = BriefingMode.fromSlug(s.slug) {
                    // 晨报/收工是「每天固定时间跑一次」，不是「每 N 分钟推送一次」；
                    // 这里给成天的时刻表（30 分钟一档），真正的触发时间存 meta（morning_brief_at / evening_wrap_at）。
                    Picker("", selection: Binding(
                        get: { QuietHours.parseMinutes(MorningBrief.startText(mode)) ?? 8 * 60 },
                        set: { m in MorningBrief.setStart(mode, QuietHours.format(m)) }
                    )) {
                        ForEach(mode.timeChoices, id: \.self) { m in
                            Text("每天 \(QuietHours.format(m))").tag(m)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 128)
                    .disabled(s.enabled == 0)
                    .help("每天到这个点只跑一次（错过会在 \(mode.maxDelayMinutes / 60) 小时内补跑）")
                } else {
                    Picker("", selection: Binding(get: { s.intervalMinutes }, set: { m in
                        store.setScheduleInterval(s.id, m)
                    })) {
                        ForEach(Scheduler.intervalChoices, id: \.self) { m in
                            Text(m < 60 ? "每 \(m) 分钟" : "每 \(m / 60) 小时").tag(m)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 118)
                    .disabled(s.enabled == 0)
                }
                V3SetSwitch(isOn: Binding(get: { s.enabled == 1 }, set: { on in
                    store.setScheduleEnabled(s.id, on)
                }))
                if runningScheduleId == s.id {
                    ProgressView().controlSize(.small).frame(width: 68, height: 34)
                } else {
                    V3Button("立即执行", kind: .secondary) {
                        runningScheduleId = s.id
                        Scheduler.shared.runNow(s.id)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            runningScheduleId = 0
                        }
                    }
                    .disabled(runningScheduleId == s.id)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "clock").font(.system(size: 9.5))
                Text(s.lastRun.isEmpty
                     ? "尚未执行 · 打开开关后 \(s.intervalMinutes < 60 ? "每 \(s.intervalMinutes) 分钟" : "每 \(s.intervalMinutes / 60) 小时")自动跑一次"
                     : "上次：\(DateUtil.relative(s.lastRun)) · \(s.lastResult)")
                    .font(.system(size: 10.5))
            }
            .foregroundStyle(V3Color.text3)
            .padding(.leading, 42)
        }
        .padding(.vertical, 12)
    }

    private func changePassword() {
        pwMessage = ""
        let had = app.hasPassword
        if had {
            guard Security.verify(password: oldPassword) else { pwMessage = "❌ 当前密码错误"; return }
        }
        guard newPassword.count >= 6 else { pwMessage = "❌ 新密码至少 6 位"; return }
        guard newPassword == confirmPassword else { pwMessage = "❌ 两次输入不一致"; return }
        Security.setPassword(newPassword)
        app.hasPassword = true
        oldPassword = ""; newPassword = ""; confirmPassword = ""
        pwMessage = had ? "✅ 密码已更新" : "✅ 密码已设置"
        if !lockMessage.isEmpty { lockMessage = "" }
    }

    private func clearDemo() {
        for p in store.projects where p.name.hasPrefix("示例·") { store.deleteProject(p.id) }
        for m in store.members where m.name.hasPrefix("示例·") { store.deleteMember(m.id) }
        for t in store.tasks where store.projects.contains(where: { $0.id == t.projectId }) == false && t.projectId != 0 {
            store.deleteTask(t.id)
        }
        for e in store.events where e.title.hasPrefix("示例·") { store.deleteEvent(e.id) }
        for r in store.reports where r.title.hasPrefix("示例") { store.deleteReport(r.id) }
        for m in store.meetings where m.title.hasPrefix("示例·") { store.deleteMeeting(m.id) }
    }
}
