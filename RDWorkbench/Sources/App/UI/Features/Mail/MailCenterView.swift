import SwiftUI
import AppKit

// MARK: - 邮箱中心（v3「Atmosphere」：胶囊状态条 + 三栏账 / 列表 / 阅读）
//
// 职责：邮箱主界面骨架——左栏账户与文件夹、中栏邮件 / 草稿列表、顶部状态胶囊与同步与导入 / 写邮件入口。
// 位置：UI/Features/Mail 展示层；数据全部来自 store，动作通过 Store / MailService 走。
// 视觉：ui/design 子页面 P04（mail.html + sub.css .mail/.acct/.mail-item/.mail-body/.mail-label）——
//       面板内 190px 账户栏 / 1fr 邮件列表 / 1.15fr 阅读正文；CSS 是尺寸与间距的唯一来源。
// 注意：右栏阅读面板在 MailReadingPane.swift，各个 sheet 已拆成独立文件，本文件只负责选中态与 sheet 开关；
//       列表排序是「mail_date 倒序、已读不沉底」的邮箱标准行为，别改成未读置顶。

struct MailCenterView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession

    @State private var selectedAccountId: Int64 = 0     // 0 = 全部账户
    @State private var folder = "收件箱"
    @State private var selectedMailId: Int64 = 0
    @State private var selectedDraftId: Int64 = 0
    @State private var search = ""

    @State private var showImport = false
    @State private var showCompose = false
    @State private var editingAccount: MailAccount?
    @State private var composePrefill: MailDraft?
    @State private var summaryFor: MailItem?
    @State private var summaryText = ""
    @State private var summarizing = false
    @State private var syncing = false
    @State private var syncMessage = ""
    @State private var syncDetails: [String] = []
    @State private var showSyncDetails = false
    @State private var showUnreadOnly = false
    @State private var toastText: String?
    /// 列表 / 正文的分栏比例（CSS 的 1fr : 1.15fr ≈ 0.465）。拖动中间分隔线调整，最小宽度在布局里夹紧。
    @AppStorage("mail.splitRatioV3") private var splitRatio: Double = 0.465
    @State private var dragStartListWidth: CGFloat?

    private let folders = ["收件箱", "星标", "全部", "草稿箱"]

    private var listMails: [MailItem] {
        var arr = store.mails
        if selectedAccountId != 0 { arr = arr.filter { $0.accountId == selectedAccountId } }
        switch folder {
        case "收件箱": arr = arr.filter { $0.folder == "收件箱" }
        case "星标": arr = arr.filter { $0.isStarred == 1 }
        default: break
        }
        if showUnreadOnly { arr = arr.filter { $0.isRead == 0 } }
        if !search.isEmpty {
            arr = arr.filter { $0.subject.contains(search) || $0.fromAddr.contains(search) || $0.body.contains(search) }
        }
        // 标准邮箱行为：按时间倒序，已读邮件不沉底；未读只靠蓝点+加粗区分
        return arr.sorted { $0.mailDate > $1.mailDate }
    }

    private var listDrafts: [MailDraft] {
        if selectedAccountId == 0 { return store.mailDrafts }
        return store.mailDrafts.filter { $0.accountId == selectedAccountId }
    }

    private var selectedMail: MailItem? { store.mails.first { $0.id == selectedMailId } }

    /// 当前账户+文件夹范围下的未读数
    private var unreadCount: Int {
        var arr = store.mails
        if selectedAccountId != 0 { arr = arr.filter { $0.accountId == selectedAccountId } }
        switch folder {
        case "收件箱": arr = arr.filter { $0.folder == "收件箱" }
        case "星标": arr = arr.filter { $0.isStarred == 1 }
        default: break
        }
        return arr.filter { $0.isRead == 0 }.count
    }

    /// 全库未读数（状态胶囊口径）
    private var unreadTotal: Int { store.mails.filter { $0.isRead == 0 }.count }
    private var selectedDraft: MailDraft? { store.mailDrafts.first { $0.id == selectedDraftId } }

    /// 最近一次同步时间（真实字段取所有账户 lastSync 最大值 → "11:24 同步"）
    private var lastSyncLabel: String? {
        let syncs = store.mailAccounts.map { $0.lastSync }.filter { !$0.isEmpty }
        guard let last = syncs.max() else { return nil }
        let hm = last.count > 10 ? String(last.suffix(5)) : last
        return "\(hm) 同步"
    }

    // MARK: - 主体

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("邮箱中心")
                V3Pill("账户", count: "\(store.configuredAccounts.count)/\(store.mailAccounts.count)")
                V3Pill("未读", count: "\(unreadTotal)")
                if let sync = lastSyncLabel { V3Pill(sync) }
                if !syncDetails.isEmpty {
                    V3Button("查看结果", systemName: "list.bullet.rectangle", kind: .mini) {
                        showSyncDetails.toggle()
                    }
                    .popover(isPresented: $showSyncDetails) { syncDetailsPopover }
                }
                Spacer(minLength: 8)
                V3Button(syncing ? "同步中" : "同步收件箱", systemName: "arrow.clockwise", kind: .secondary) {
                    syncNow()
                }
                .disabled(syncing)
                .opacity(syncing ? 0.65 : 1)
                V3Button("导入", systemName: "tray.and.arrow.down", kind: .secondary) {
                    showImport = true
                }
                V3Button("写邮件", systemName: "square.and.pencil", kind: .primary) {
                    composePrefill = nil
                    showCompose = true
                }
            }
            mailPanel
        }
        .v3Toast($toastText)
        .onChange(of: syncMessage) { _, message in
            guard !message.isEmpty else { return }
            toastText = message
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if toastText == message { toastText = nil }
            }
        }
        .sheet(isPresented: $showImport) {
            MailImportSheet().environmentObject(store)
        }
        .sheet(isPresented: $showCompose) {
            MailComposeSheet(accountId: selectedAccountId, draft: composePrefill).environmentObject(store)
        }
        .sheet(item: $editingAccount) { a in
            MailAccountSheet(account: a).environmentObject(store)
        }
        .sheet(item: $summaryFor) { mail in
            MailSummarySheet(mail: mail, text: $summaryText, loading: summarizing).environmentObject(store)
        }
        .task {
            await autoSync()
            autoSelectFirstIfNeeded()
            openSheetIfRequested()
        }
        // 首次进入时邮件可能还没加载完（--open-mail 直开时 store.mails 为空）→ 数据到位后再补一次选中
        .onChange(of: store.mails.count) { _, _ in
            autoSelectFirstIfNeeded()
        }
    }

    /// 自动化验收：--open-mail-account 直接弹出待配置账户的配置表
    private func openSheetIfRequested() {
        guard CommandLine.arguments.contains("--open-mail-account") else { return }
        let target = store.mailAccounts.first { $0.provider == "阿里企业邮" }
            ?? store.mailAccounts.first { !$0.isConfigured }
        guard let a = target else { return }
        editingAccount = a
    }

    /// 首次进入对齐视觉稿：默认落到当前列表第一封（不改变已读状态），避免右栏大片空态。
    private func autoSelectFirstIfNeeded() {
        guard selectedMailId == 0, selectedDraftId == 0 else { return }
        if folder == "草稿箱" {
            if let d = listDrafts.first { selectedDraftId = d.id }
        } else if let m = listMails.first {
            selectedMailId = m.id
        }
    }

    private var syncDetailsPopover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(syncDetails.indices, id: \.self) { index in
                    Text(syncDetails[index]).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .frame(width: 340)
        .frame(idealHeight: 160, maxHeight: 240)
    }

    // MARK: - 玻璃面板 · 三栏

    private var mailPanel: some View {
        V3Panel(fill: true) {
            GeometryReader { geo in
                let accountsWidth: CGFloat = 190
                let dividerWidth: CGFloat = 8
                let available = max(0, geo.size.width - accountsWidth - dividerWidth)
                let minList: CGFloat = 280
                let minReading: CGFloat = 300
                let maxList = max(minList, available - minReading)
                let listWidth = min(max(available * CGFloat(splitRatio), minList), maxList)

                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        accountsColumn.frame(width: accountsWidth)
                        listColumn.frame(width: listWidth)
                        readingPanel.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    mailSplitDivider(available: available, minList: minList, maxList: maxList, listWidth: listWidth)
                        .frame(width: dividerWidth)
                        .frame(maxHeight: .infinity)
                        .offset(x: accountsWidth + listWidth - dividerWidth / 2)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    // MARK: 左栏 · 账户与文件夹

    private var accountsColumn: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    columnLabel("账户")

                    MailAccountRow(
                        badge: "全",
                        badgeColor: V3Color.brand,
                        title: "全部邮件",
                        subtitle: "\(store.mails.count) 封 · \(unreadTotal) 未读",
                        unread: 0,
                        stateColor: nil,
                        selected: selectedAccountId == 0
                    ) { selectedAccountId = 0 }

                    ForEach(store.mailAccounts) { a in
                        accountRow(a)
                            .contextMenu {
                                Button("立即同步") { syncAccount(a) }
                                    .disabled(syncing || a.enabled != 1)
                                Button("账户配置") { editingAccount = a }
                                Divider()
                                Button("删除账户", role: .destructive) { store.deleteMailAccount(a.id) }
                            }
                    }

                    addAccountButton

                    columnLabel("文件夹").padding(.top, 18)

                    ForEach(folders, id: \.self) { f in
                        MailFolderRow(
                            title: f,
                            count: folderCount(f),
                            selected: folder == f
                        ) {
                            folder = f
                            selectedMailId = 0
                            selectedDraftId = 0
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if store.configuredAccounts.isEmpty {
                Button { editingAccount = store.mailAccounts.first ?? MailAccount() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 10, weight: .medium))
                        Text("账户未配置，先填密码").font(V3Font.microRegular)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(V3Color.warning)
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(V3Color.warningBg, in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .trailing) { Rectangle().fill(V3Color.line).frame(width: 1) }
    }

    private func columnLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(V3Color.text3)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addAccountButton: some View {
        Button { editingAccount = MailAccount() } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle").font(.system(size: 11, weight: .medium))
                Text("添加邮箱账户").font(V3Font.caption)
                Spacer(minLength: 0)
            }
            .foregroundStyle(V3Color.brand)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private func accountRow(_ a: MailAccount) -> some View {
        MailAccountRow(
            badge: providerBadge(a.provider),
            badgeColor: providerColor(a.provider),
            title: a.displayName.isEmpty ? a.provider : a.displayName,
            subtitle: a.address.isEmpty ? "未配置地址" : a.address,
            unread: accountUnread(a.id),
            stateColor: a.isConfigured ? (a.lastError.isEmpty ? V3Color.success : V3Color.warning) : V3Color.textFaint,
            selected: selectedAccountId == a.id
        ) { selectedAccountId = a.id }
    }

    private func accountUnread(_ id: Int64) -> Int {
        store.mails.filter { $0.accountId == id && $0.isRead == 0 }.count
    }

    private func folderCount(_ f: String) -> Int {
        let scoped = store.mails.filter { selectedAccountId == 0 || $0.accountId == selectedAccountId }
        switch f {
        case "草稿箱": return listDrafts.count
        case "星标": return scoped.filter { $0.isStarred == 1 }.count
        case "收件箱": return scoped.filter { $0.folder == "收件箱" }.count
        default: return scoped.count
        }
    }

    private func providerBadge(_ p: String) -> String {
        switch p {
        case "QQ", "qq": return "Q"
        default: return String(p.prefix(2))
        }
    }

    /// 账户图标底色（视觉稿：163=红 / QQ=蓝 / 126=品牌浅紫；其它落品牌色）
    private func providerColor(_ p: String) -> Color {
        switch p {
        case "163": return V3Color.danger
        case "QQ", "qq": return V3Color.info
        case "126": return V3Color.brandAccent
        default: return V3Color.brand
        }
    }

    // MARK: 中栏 · 搜索 + 列表

    private var listColumn: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                searchField
                HStack(spacing: 6) {
                    unreadFilterButton
                    if unreadCount > 0 {
                        Text("\(unreadCount) 封未读")
                            .font(V3Font.microRegular)
                            .foregroundStyle(V3Color.text3)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 8)

            Rectangle().fill(V3Color.line).frame(height: 1)

            listContent
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(V3Color.text3)
            TextField("搜索主题、发件人、正文", text: $search)
                .textFieldStyle(.plain)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(V3Color.textFaint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
            .fill(Color.white.opacity(0.70)))
        .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
            .strokeBorder(V3Color.line, lineWidth: 1))
    }

    private var unreadFilterButton: some View {
        Button { showUnreadOnly.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: showUnreadOnly ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 10))
                Text(showUnreadOnly ? "只看未读" : "全部邮件")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(showUnreadOnly ? V3Color.brand : V3Color.text3)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(showUnreadOnly ? V3Color.brandSoft : Color.white.opacity(0.70)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(showUnreadOnly ? V3Color.brandLine : V3Color.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var listContent: some View {
        if folder == "草稿箱" {
            if listDrafts.isEmpty {
                VStack(spacing: 0) {
                    V3EmptyHint(text: "还没有草稿", detail: "点右上「写邮件」起草")
                        .padding(12)
                    Spacer(minLength: 0)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(listDrafts) { d in
                            MailDraftRow(draft: d, selected: selectedDraftId == d.id) {
                                selectedDraftId = d.id
                                selectedMailId = 0
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
            }
        } else if listMails.isEmpty {
            VStack(spacing: 0) {
                V3EmptyHint(text: "这个文件夹还没有邮件", detail: "点右上「导入」或「同步收件箱」")
                    .padding(12)
                Spacer(minLength: 0)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(listMails) { m in
                        MailListRow(mail: m, selected: selectedMailId == m.id) {
                            selectedMailId = m.id
                            selectedDraftId = 0
                            if m.isRead == 0 { store.setMailRead(m.id, true) }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: 右栏 · 阅读 / 草稿编辑（面板实现在 MailReadingPane.swift）

    private var readingPanel: some View {
        MailReadingPane(
            mail: selectedMail,
            draft: selectedDraft,
            onSummarize: { m in
                summaryFor = m
                summaryText = ""
                summarize(m)
            },
            onReply: { m in
                composePrefill = MailDraft(accountId: m.accountId, toAddr: m.fromAddr,
                                           subject: "回复：" + m.subject,
                                           body: "\n\n—— 回复 \(m.fromName.isEmpty ? m.fromAddr : m.fromName)\n> " + m.body.prefix(120))
                showCompose = true
            },
            onDeleteMail: { m in
                store.deleteMail(m.id)
                selectedMailId = 0
            },
            onContinueDraft: { d in
                composePrefill = d
                showCompose = true
            },
            onDeleteDraft: { d in
                store.deleteMailDraft(d.id)
                selectedDraftId = 0
            }
        )
    }

    /// 列表 / 正文之间的分隔线：可左右拖动，宽度夹在「列表 ≥280、正文 ≥300」之间。
    private func mailSplitDivider(available: CGFloat, minList: CGFloat, maxList: CGFloat, listWidth: CGFloat) -> some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill((dragStartListWidth != nil) ? V3Color.brand.opacity(0.55) : V3Color.line)
                .frame(width: (dragStartListWidth != nil) ? 2 : 1)
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard available > 0 else { return }
                    if dragStartListWidth == nil { dragStartListWidth = listWidth }
                    let start = dragStartListWidth ?? listWidth
                    let proposed = start + value.translation.width
                    let clamped = min(max(proposed, minList), maxList)
                    splitRatio = Double(clamped / available)
                }
                .onEnded { _ in dragStartListWidth = nil }
        )
        .help("拖动调整列表与正文宽度（各自最小 280 / 300pt）")
    }

    // MARK: 动作

    private func autoSync() async {
        guard !remote.onlineMode, !store.configuredAccounts.isEmpty else { return }
        let before = store.mails.count
        await MailService.autoSyncIfNeeded(store: store)
        let added = store.mails.count - before
        if added > 0, !syncing { syncMessage = "已自动同步，新增 \(added) 封邮件" }
    }

    private func syncNow() {
        guard !syncing else { return }
        // 在线模式：点收信触发服务端 IMAP，客户端只读结果
        if remote.onlineMode {
            syncOnline()
            return
        }
        syncing = true
        syncDetails = []
        syncMessage = "正在同步…"
        Task {
            let r = await MailService.syncAll(store: store)
            syncing = false
            if r.accounts == 0 {
                syncMessage = "还没有可用账户，请先填地址与密码"
            } else if r.errors.isEmpty {
                syncMessage = "同步完成：新增 \(r.newMails) 封"
            } else {
                syncMessage = "同步完成（新增 \(r.newMails) 封），失败：\(r.errors.first ?? "")"
            }
        }
    }

    private func syncAccount(_ a: MailAccount) {
        guard !syncing, a.enabled == 1 else { return }
        if remote.onlineMode {
            syncOnline(accountId: a.id)
            return
        }
        guard a.imapReady else {
            editingAccount = a
            return
        }
        syncing = true
        syncDetails = []
        syncMessage = "正在同步 \(a.displayName)…"
        Task {
            do {
                let n = try await MailService.sync(a, store: store)
                syncMessage = "\(a.displayName) 同步完成：新增 \(n) 封"
            } catch {
                syncMessage = "\(a.displayName) 同步失败：\(MailService.message(error))"
            }
            syncing = false
        }
    }

    private func syncOnline(accountId: Int64? = nil) {
        syncing = true
        syncDetails = []
        showSyncDetails = false
        syncMessage = "正在通过服务端收信…"
        Task {
            defer { syncing = false }
            if RemoteBridge.shared.snapshot == nil, let error = await remote.refreshMail() {
                syncMessage = "读取邮箱账户失败"
                syncDetails = [error]
                showSyncDetails = true
                return
            }
            let accounts = store.mailAccounts.filter { $0.enabled == 1 && (accountId == nil || $0.id == accountId) }
            guard !accounts.isEmpty else {
                syncMessage = "没有可用的服务端邮箱账户"
                return
            }

            var total = 0
            var failures: [(id: Int64, name: String, error: Error)] = []
            var details: [String] = []
            for account in accounts {
                let name = account.displayName.isEmpty ? account.address : account.displayName
                do {
                    let count = try await remote.syncMailAccount(account.id)
                    total += count
                    details.append(count == 0 ? "\(name) · 无新邮件" : "\(name) · 新增 \(count) 封")
                } catch {
                    failures.append((account.id, name, error))
                }
            }

            let refreshError = await remote.refreshMail()
            for failure in failures {
                var reason = RemoteSession.remoteErrorText(failure.error)
                if case RemoteError.business(40001, _) = failure.error, refreshError == nil,
                   let detail = store.mailAccounts.first(where: { $0.id == failure.id })?.lastError, !detail.isEmpty {
                    reason = detail
                }
                details.append("\(failure.name) · 同步失败：\(reason)")
            }
            syncMessage = failures.isEmpty
                ? (total == 0 ? "同步完成，无新邮件" : "同步完成，新增 \(total) 封")
                : "新增 \(total) 封，\(failures.count) 个账户同步失败"
            if let refreshError {
                syncMessage += " · 刷新失败"
                details.append("邮件列表刷新失败：\(refreshError)")
            }
            syncDetails = details
            showSyncDetails = !failures.isEmpty || refreshError != nil
        }
    }

    private func summarize(_ m: MailItem) {
        summarizing = true
        Task {
            let user = "未读邮件：\n- [\(store.accountName(m.accountId))] \(m.mailDate) 发件人：\(m.fromName.isEmpty ? m.fromAddr : m.fromName)｜主题：\(m.subject)｜分类：\(m.label)\n  节选：\(m.body.prefix(600))"
            let out = (try? await MailAgentRunner.run(slug: "mail-digest", user: user, store: store)) ?? "❌ 生成失败，请检查 AI 服务配置"
            summaryText = out
            summarizing = false
            store.addMailLog(slug: "mail-digest", title: "单封摘要：\(String(m.subject.prefix(18)))", detail: String(out.prefix(160)))
        }
    }
}

// MARK: - 左栏行（账户 / 文件夹）

/// `.acct`：HStack gap 9、padding 9×8、圆角 9；选中 brand 10%、悬停 brand 6%。
private struct MailAccountRow: View {
    let badge: String
    let badgeColor: Color
    let title: String
    let subtitle: String
    let unread: Int
    let stateColor: Color?
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text(badge)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(badgeColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(V3Font.labelStrong)
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let stateColor {
                    Circle().fill(stateColor).frame(width: 5, height: 5)
                }
                if unread > 0 {
                    Text("\(unread)")
                        .font(V3Font.num(10))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(V3Color.danger, in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .fill(selected ? V3Color.brand.opacity(0.10)
                      : (hovering ? V3Color.brand.opacity(0.06) : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 文件夹行：与 `.acct` 同尺寸，无图标，右侧 10pt 计数。
private struct MailFolderRow: View {
    let title: String
    let count: Int
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text(title)
                    .font(V3Font.labelStrong)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(.system(size: 10))
                    .foregroundStyle(V3Color.text3)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .fill(selected ? V3Color.brand.opacity(0.10)
                      : (hovering ? V3Color.brand.opacity(0.06) : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 中栏行（邮件 / 草稿）

/// `.mail-item`：padding 12×10、圆角 9、底部 1px line；悬停白 80%、选中 brand 9%。
private struct MailListRow: View {
    let mail: MailItem
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    private var sender: String { mail.fromName.isEmpty ? mail.fromAddr : mail.fromName }
    private var title: String {
        let subject = mail.subject.isEmpty ? "（无主题）" : mail.subject
        return sender.isEmpty ? subject : "\(sender) · \(subject)"
    }
    private var preview: String {
        mail.body.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var timeText: String {
        mail.mailDate.count > 10 ? String(mail.mailDate.suffix(5)) : mail.mailDate
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    if mail.isRead == 0 {
                        Circle().fill(V3Color.brand).frame(width: 6, height: 6)
                    }
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(mail.isRead == 0 ? V3Color.text : V3Color.text2)
                        .lineLimit(1)
                }
                Text(preview)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                    .padding(.top, 4)
                HStack(spacing: 8) {
                    if !mail.label.isEmpty {
                        V3Tag(mail.label, tone: MailRules.v3Tone(mail.label))
                    }
                    if mail.isStarred == 1 {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(V3Color.warning)
                    }
                    Spacer(minLength: 0)
                    Text(timeText)
                        .font(V3Font.num(10, .regular))
                        .foregroundStyle(V3Color.text3)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .fill(selected ? V3Color.brand.opacity(0.09)
                      : (hovering ? Color.white.opacity(0.80) : Color.clear)))
            .overlay(alignment: .bottom) {
                Rectangle().fill(V3Color.line).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct MailDraftRow: View {
    let draft: MailDraft
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(draft.subject.isEmpty ? "（无主题）" : draft.subject)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    V3Tag(draft.status, tone: draft.status == "已发送" ? .done : .neutral)
                }
                Text("收件人：\(draft.toAddr.isEmpty ? "未填" : draft.toAddr)")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                    .padding(.top, 4)
                HStack(spacing: 0) {
                    Text(draft.createdAt)
                        .font(V3Font.num(10, .regular))
                        .foregroundStyle(V3Color.text3)
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .fill(selected ? V3Color.brand.opacity(0.09)
                      : (hovering ? Color.white.opacity(0.80) : Color.clear)))
            .overlay(alignment: .bottom) {
                Rectangle().fill(V3Color.line).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
