import SwiftUI

// MARK: - 邮箱 Agent 中心（5 个邮件 Agent + 自定义占位）
//
// 职责：邮件 Agent 运营页——页头收发通道状态、三项统计、6 张卡片（开关 / 执行记录 / 快捷操作）、执行动态。
// 位置：UI/Features/Mail 展示层，由总管事页侧栏进入；动作走 MailAgentRunner / MailService。
// 注意：自动摘要「每天 9 点后首次打开补跑一次」是本地 App 无后台守护的折中，别改成定时器反复触发；
//       撰写 / 队列 / 简报 / 新建这几个 sheet 已拆成独立文件，本文件只留入口与开关。

struct MailAgentsView: View {
    @EnvironmentObject var store: Store

    @State private var showCompose = false
    @State private var showQueue = false
    @State private var showNewAgent = false
    @State private var showDigest = false
    @State private var digestText = ""
    @State private var digestLoading = false
    @State private var qaInput = ""
    @State private var qaAnswer = ""
    @State private var qaLoading = false
    @State private var toast = ""
    @State private var showAccount = false

    private func agent(_ slug: String) -> AgentItem? { store.agent(slug: slug) }

    private func enabled(_ slug: String) -> Bool { (agent(slug)?.enabled ?? 0) == 1 }

    private func toggle(_ slug: String) -> Binding<Bool> {
        Binding(get: { enabled(slug) },
                set: { on in
                    if let a = agent(slug) { store.setAgentEnabled(a.id, on) }
                })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.sectionGap) {
                header
                statRow
                grid
                logStrip
            }
            .padding(.horizontal, DSSpacing.pagePadding)
            .padding(.vertical, 28)
        }
        .background(DSColor.bg)
        .sheet(isPresented: $showCompose) { MailComposeSheet(accountId: 0).environmentObject(store) }
        .sheet(isPresented: $showQueue) { MailOutboxSheet().environmentObject(store) }
        .sheet(isPresented: $showNewAgent) { MailNewAgentSheet().environmentObject(store) }
        .sheet(isPresented: $showDigest) { MailDigestSheet(text: $digestText, loading: digestLoading).environmentObject(store) }
        .sheet(isPresented: $showAccount) {
            MailAccountSheet(account: store.mailAccounts.first ?? MailAccount()).environmentObject(store)
        }
        .task { await autoDigestIfNeeded() }
    }

    // MARK: 页头

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                DSPageHeader(subtitle: "邮件摘要 / 智能分类 / 撰写 / 发送助理 / 问答，可开关可编辑")
                Spacer()
                HStack(spacing: 8) {
                    Button { showAccount = true } label: {
                        Label("账户配置", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .buttonStyle(.dsSecondary)
                    Button { showNewAgent = true } label: { Label("新建 Agent", systemImage: "plus") }
                        .buttonStyle(.dsPrimary)
                }
                .padding(.top, 4)
            }
            connectionStrip
        }
    }

    /// 收发通道状态：没配账户时，邮件类 Agent 是空转的，必须显性提示
    private var connectionStrip: some View {
        let ready = store.configuredAccounts.count
        let total = store.mailAccounts.count
        let last = store.mailAccounts.map { $0.lastSync }.filter { !$0.isEmpty }.max() ?? ""
        let failed = store.mailAccounts.filter { !$0.lastError.isEmpty }
        return HStack(spacing: 8) {
            Image(systemName: ready > 0 ? "checkmark.shield" : "exclamationmark.shield")
                .font(.system(size: 11))
                .foregroundStyle(ready > 0 ? DSColor.success : DSColor.warning)
            Text(ready > 0 ? "收发通道已就绪：\(ready)/\(total) 个账户可收可发" : "收发通道未配置：\(total) 个账户都缺地址或密码")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
            if !last.isEmpty {
                Text("· 最近同步 \(last)").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
            }
            if let f = failed.first {
                Text("· \(f.displayName)：\(f.lastError)").font(DSFont.micro).foregroundStyle(DSColor.warningText).lineLimit(1)
            }
            Spacer(minLength: 0)
            if ready == 0 {
                Button("去配置") { showAccount = true }
                    .buttonStyle(.plain)
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.primary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous)
            .fill(ready > 0 ? DSColor.successSoft.opacity(0.5) : DSColor.warningSoft.opacity(0.6)))
    }

    private var statRow: some View {
        HStack(spacing: DSSpacing.md) {
            statTile(value: "\(MailStats.processedToday(store))", label: "今日处理邮件",
                     systemName: "envelope.open", tint: DSColor.primary, soft: DSColor.primarySoft)
            statTile(value: "\(MailStats.draftsToday(store))", label: "AI 起草邮件",
                     systemName: "square.and.pencil", tint: DSColor.accent, soft: DSColor.accentSoft)
            statTile(value: String(format: "%.1fh", MailStats.savedHoursThisWeek(store)), label: "本周节省时长",
                     systemName: "clock", tint: DSColor.success, soft: DSColor.successSoft)
        }
    }

    private func statTile(value: String, label: String, systemName: String, tint: Color, soft: Color) -> some View {
        HStack(spacing: 12) {
            DSIconTile(systemName: systemName, tint: tint, soft: soft, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(DSFont.metricSmall).foregroundStyle(DSColor.text)
                Text(label).font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous).fill(DSColor.surface))
        .overlay(RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
        .frame(maxWidth: .infinity)
    }

    // MARK: 卡片网格

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: DSSpacing.md),
                            GridItem(.flexible(), spacing: DSSpacing.md)],
                  spacing: DSSpacing.md) {
            digestCard
            classifyCard
            composeCard
            sendCard
            qaCard
            newAgentCard
        }
    }

    private var digestCard: some View {
        agentCard(slug: "mail-digest", icon: "doc.text.magnifyingglass",
                  title: "邮件摘要 Agent", mode: "自动运行",
                  desc: "每天 9:00 汇总三个账户的未读邮件，生成今日邮件简报（必须处理 / 需回复 / 可忽略）。") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("未读").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                    Text("\(store.mails.filter { $0.isRead == 0 }.count) 封")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(DSColor.primary)
                    Spacer(minLength: 0)
                    if let last = DB.shared.metaGet("mail_digest_last") {
                        Text("上次简报 \(last)").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                    }
                }
                Button {
                    runDigest()
                } label: {
                    Label(digestLoading ? "生成中…" : "立即生成简报", systemImage: "sparkles")
                        .font(DSFont.caption)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.dsSecondary)
                .disabled(digestLoading || !enabled("mail-digest"))
            }
        }
    }

    private var classifyCard: some View {
        agentCard(slug: "mail-classify", icon: "tag",
                  title: "智能分类 Agent", mode: "自动运行",
                  desc: "新邮件实时归类为工作 / 通知 / 营销 / 告警并打标签，本地规则引擎，零延迟零成本。") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    ForEach(MailRules.labels, id: \.self) { l in
                        DSTag(text: "\(l) \(MailStats.countByLabel(store, label: l))", tone: MailRules.tone(l))
                    }
                    Spacer(minLength: 0)
                }
                Button {
                    let changed = store.reclassifyAllMails()
                    store.addMailLog(slug: "mail-classify", title: "重新分类完成", detail: "变更 \(changed) 封")
                    toast = "已重跑分类，变更 \(changed) 封"
                } label: {
                    Label("重新分类全部", systemImage: "arrow.triangle.2.circlepath")
                        .font(DSFont.caption)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.dsSecondary)
                .disabled(!enabled("mail-classify"))
            }
        }
    }

    private var composeCard: some View {
        agentCard(slug: "mail-compose", icon: "square.and.pencil",
                  title: "撰写邮件 Agent", mode: "手动触发",
                  desc: "输入要点、选语气，生成可直接发送的完整正文；生成后进草稿，确认再发。") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Text("输入").font(DSFont.micro).foregroundStyle(DSColor.textTertiary).frame(width: 28, alignment: .leading)
                    Text("确认腾讯云年付续费，要求 12 月前开票，语气正式")
                        .font(DSFont.micro).foregroundStyle(DSColor.textSecondary).lineLimit(2)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DSColor.surfaceAlt))

                HStack(alignment: .top, spacing: 6) {
                    Text("输出").font(DSFont.micro).foregroundStyle(DSColor.textTertiary).frame(width: 28, alignment: .leading)
                    Text("主题：关于腾讯云年付续费与开票时间的确认\n正文：您好，确认续费 12 个月…")
                        .font(DSFont.micro).foregroundStyle(DSColor.textSecondary).lineLimit(2)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DSColor.primarySoft.opacity(0.5)))

                Button { showCompose = true } label: {
                    Label("写一封", systemImage: "square.and.pencil").font(DSFont.caption).frame(maxWidth: .infinity)
                }
                .buttonStyle(.dsSecondary)
                .disabled(!enabled("mail-compose"))
            }
        }
    }

    private var sendCard: some View {
        agentCard(slug: "mail-send-assist", icon: "paperplane",
                  title: "发送助理 Agent", mode: "手动触发",
                  desc: "定时发送、最佳送达时间建议、未回复跟进话术、30 秒内撤回。默认关闭，避免误发对外邮件。") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    DSTag(text: enabled("mail-send-assist") ? "已启用" : "已关闭", tone: enabled("mail-send-assist") ? .success : .neutral)
                    Text("队列 \(store.mailOutbox.filter { $0.status == "待发送" }.count) 条")
                        .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                    Spacer(minLength: 0)
                }
                Button { showQueue = true } label: {
                    Label("查看发送队列", systemImage: "tray.full").font(DSFont.caption).frame(maxWidth: .infinity)
                }
                .buttonStyle(.dsSecondary)
                .disabled(!enabled("mail-send-assist"))
            }
        }
    }

    private var qaCard: some View {
        agentCard(slug: "mail-qa", icon: "questionmark.bubble",
                  title: "邮件问答 Agent", mode: "自动运行",
                  desc: "用自然语言查邮件库：谁提过预算、上次报价多少、有没有发票邮件，直接给答案并标注来源。") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    TextField("例：腾讯云的续费金额是多少？", text: $qaInput)
                        .textFieldStyle(.plain)
                        .font(DSFont.caption)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DSColor.surfaceAlt))
                        .onSubmit { askQuestion() }
                    Button { askQuestion() } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 17))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(qaInput.isEmpty ? DSColor.textTertiary : DSColor.primary)
                    .disabled(qaInput.trimmingCharacters(in: .whitespaces).isEmpty || qaLoading || !enabled("mail-qa"))
                }
                if qaLoading {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("检索邮件中…").font(DSFont.micro).foregroundStyle(DSColor.textTertiary) }
                } else if !qaAnswer.isEmpty {
                    Text(qaAnswer)
                        .font(DSFont.micro)
                        .foregroundStyle(DSColor.textSecondary)
                        .lineLimit(5)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DSColor.primarySoft.opacity(0.5)))
                }
            }
        }
    }

    private var newAgentCard: some View {
        Button { showNewAgent = true } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus.circle.dashed").font(.system(size: 22)).foregroundStyle(DSColor.textTertiary)
                Text("新建自定义 Agent").font(DSFont.bodyStrong).foregroundStyle(DSColor.textSecondary)
                Text("自行配置触发条件与动作，例如「发票归档」「客户跟进提醒」")
                    .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 168)
            .background(
                RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .foregroundStyle(DSColor.borderSoft)
            )
            .background(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous).fill(DSColor.surface.opacity(0.5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 通用卡片骨架

    private func agentCard<Content: View>(slug: String, icon: String, title: String, mode: String,
                                          desc: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                DSIconTile(systemName: icon, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DSFont.bodyStrong).foregroundStyle(DSColor.text)
                    HStack(spacing: 5) {
                        DSTag(text: mode, tone: mode == "自动运行" ? .success : .neutral)
                        if let last = store.lastMailLog(slug: slug) {
                            Text(DateUtil.relative(last.createdAt))
                                .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Toggle("", isOn: toggle(slug)).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }

            Text(desc)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            content()

            Divider().overlay(DSColor.divider)

            HStack(spacing: 6) {
                Circle()
                    .fill(store.lastMailLog(slug: slug) == nil ? DSColor.textTertiary : DSColor.success)
                    .frame(width: 5, height: 5)
                Text(store.lastMailLog(slug: slug)?.title ?? "暂无执行记录")
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(DSSpacing.cardPaddingCompact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous).fill(DSColor.surface))
        .overlay(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
    }

    // MARK: 执行动态

    private var logStrip: some View {
        DSCard(padding: DSSpacing.cardPaddingCompact) {
            HStack {
                SectionHeader(title: "Agent 执行动态", count: 0)
                Spacer()
                if !toast.isEmpty {
                    Text(toast).font(DSFont.micro).foregroundStyle(DSColor.successText)
                }
            }
            if store.mailLogs.isEmpty {
                EmptyHint(text: "还没有执行记录，导入邮件后分类/摘要会记录在这里", icon: "clock")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.mailLogs.prefix(8).enumerated()), id: \.element.id) { idx, log in
                        HStack(spacing: 10) {
                            Text(log.createdAt.count > 16 ? String(log.createdAt.suffix(5)) : log.createdAt)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(DSColor.textTertiary)
                                .frame(width: 42, alignment: .leading)
                            Circle().fill(tone(log.slug)).frame(width: 5, height: 5)
                            Text(log.title).font(DSFont.caption).foregroundStyle(DSColor.text).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(log.detail).font(DSFont.micro).foregroundStyle(DSColor.textTertiary).lineLimit(1)
                        }
                        .padding(.vertical, 6)
                        if idx < min(store.mailLogs.count, 8) - 1 { Divider().overlay(DSColor.divider) }
                    }
                }
            }
        }
    }

    private func tone(_ slug: String) -> Color {
        switch slug {
        case "mail-digest": return DSColor.success
        case "mail-classify": return DSColor.infoText
        case "mail-compose": return DSColor.warning
        case "mail-qa": return DSColor.primary
        default: return DSColor.accent
        }
    }

    // MARK: 动作

    private func runDigest() {
        digestLoading = true
        digestText = ""
        showDigest = true
        Task {
            do {
                digestText = try await MailAgentRunner.digest(store: store)
            } catch {
                digestText = "❌ " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            digestLoading = false
        }
    }

    /// 自动运行：每天 9:00 之后首次打开应用时补跑一次（本地应用无后台守护）
    private func autoDigestIfNeeded() async {
        guard enabled("mail-digest") else { return }
        // 先补一次收信，简报才有最新邮件；AI 没配就不空跑
        await MailService.autoSyncIfNeeded(store: store)
        guard !AIClient.loadConfig().apiKey.isEmpty else { return }
        let last = DB.shared.metaGet("mail_digest_last") ?? ""
        guard last != DateUtil.today(),
              Calendar.current.component(.hour, from: Date()) >= 9,
              !store.mails.filter({ $0.isRead == 0 }).isEmpty else { return }
        do {
            let out = try await MailAgentRunner.digest(store: store)
            digestText = out
            toast = "今日简报已自动生成"
        } catch {
            toast = "自动简报失败：\(error.localizedDescription)"
        }
    }

    private func askQuestion() {
        let q = qaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        qaLoading = true
        qaAnswer = ""
        Task {
            do {
                qaAnswer = try await MailAgentRunner.answer(question: q, store: store)
            } catch {
                qaAnswer = "❌ " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            qaLoading = false
        }
    }
}
