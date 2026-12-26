import SwiftUI

// MARK: - 账户配置 sheet（IMAP 收信 + SMTP 发信）
//
// 职责：新增 / 编辑邮箱账户：服务商预设、服务器端口、授权码、同步窗口，以及「测试连接」结果展示。
// 位置：UI/Features/Mail 展示层；落库走 store.saveMailAccount，连接测试走 MailService.test。
// 注意：授权码只存在输入框和（加密后的）数据库里，不要打日志或拼进提示文案；
//       服务商预设只在用户没手填显示名时覆盖，别把用户改过的名字冲掉。

struct MailAccountSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var account = MailAccount()

    @State private var authCode = ""
    @State private var testLines: [MailService.CheckLine] = []
    @State private var testing = false
    @State private var message = ""
    @State private var advanced = false
    @State private var testScroll: ScrollViewProxy?

    private var preset: MailPreset? { MailPresets.of(account.provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.id == 0 ? "添加邮箱账户" : "账户配置")
                        .font(DSFont.h3).foregroundStyle(DSColor.text)
                    Text("填好地址与密码即可收信；密码只存本机数据库，不上传")
                        .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                }
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.plain).foregroundStyle(DSColor.textMuted)
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)

            Divider().overlay(DSColor.divider)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        basicSection
                        imapSection
                        smtpSection
                        syncSection
                        testSection.id("testResult")
                    }
                    .padding(20)
                }
                .frame(height: 470)
                .onAppear { testScroll = proxy }
            }

            Divider().overlay(DSColor.divider)

            HStack(spacing: 8) {
                Button { runTest() } label: {
                    Label(testing ? "测试中…" : "测试连接", systemImage: "bolt.horizontal.circle")
                }
                .buttonStyle(.dsSecondary)
                .disabled(testing)

                if !message.isEmpty {
                    Text(message).font(DSFont.micro).foregroundStyle(DSColor.textSecondary).lineLimit(1)
                }
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(.dsSecondary)
                Button("保存") { save() }.buttonStyle(.dsPrimary)
            }
            .padding(16)
        }
        .frame(width: 620)
        .background(DSColor.surface)
        .onAppear(perform: setup)
    }

    // MARK: 各分区

    private var basicSection: some View {
        section("账户") {
            HStack(spacing: 10) {
                Text("服务商").font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
                Picker("", selection: $account.provider) {
                    ForEach(MailPresets.providers, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(width: 150)
                .onChange(of: account.provider) { _, new in applyPreset(new) }
                Spacer()
            }
            fieldRow("邮箱地址", TextField("name@qq.com", text: $account.address)
                .textFieldStyle(.roundedBorder).font(DSFont.body))
            fieldRow("显示名称", TextField("工作邮箱", text: $account.displayName)
                .textFieldStyle(.roundedBorder).font(DSFont.body))
        }
    }

    private var imapSection: some View {
        section("收信 · IMAP") {
            HStack(spacing: 10) {
                Text("服务器").font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
                TextField("imap.qq.com", text: $account.imapHost)
                    .textFieldStyle(.roundedBorder).font(DSFont.body)
                Text("端口").font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                TextField("993", value: $account.imapPort, format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 64)
                Toggle("SSL", isOn: imapTLSBinding).toggleStyle(.checkbox).font(DSFont.caption)
            }
            HStack(spacing: 10) {
                Text(preset?.passLabel ?? "密码").font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
                SecureField(preset?.passPlaceholder ?? "登录密码或专用密码", text: $authCode)
                    .textFieldStyle(.roundedBorder).font(DSFont.body)
            }
            if let p = preset, !p.authHint.isEmpty {
                hint(p.authHint, icon: "key")
            }
            if let p = preset, !p.setupURL.isEmpty, let url = URL(string: p.setupURL) {
                Link(destination: url) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.right.square").font(.system(size: 10))
                        Text("打开 \(p.name) 网页端去配置").font(DSFont.micro)
                    }
                    .foregroundStyle(DSColor.primary)
                }
            }
        }
    }

    private var smtpSection: some View {
        section("发信 · SMTP") {
            HStack(spacing: 10) {
                Text("服务器").font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
                TextField("smtp.qq.com", text: $account.smtpHost)
                    .textFieldStyle(.roundedBorder).font(DSFont.body)
                Text("端口").font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                TextField("465", value: $account.smtpPort, format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 64)
                Toggle("SSL", isOn: smtpTLSBinding).toggleStyle(.checkbox).font(DSFont.caption)
            }
            HStack(spacing: 10) {
                Text("登录名").font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
                TextField("留空＝用邮箱地址", text: $account.smtpUser)
                    .textFieldStyle(.roundedBorder).font(DSFont.body)
            }
            HStack(spacing: 10) {
                Text(preset?.passLabel ?? "密码").font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
                SecureField(advanced ? "SMTP 密码" : "与 IMAP 相同，留空即共用", text: $account.smtpPass)
                    .textFieldStyle(.roundedBorder).font(DSFont.body)
            }
            hint("SSL 关掉即明文连接（仅自建服务器用）；587 端口的 STARTTLS 暂不支持，请用 465。", icon: "exclamationmark.triangle")
        }
    }

    private var syncSection: some View {
        section("同步") {
            HStack(spacing: 10) {
                Text("首次同步").font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
                TextField("200", value: $account.syncLimit, format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 64)
                Text("封（之后每次只拉新到的邮件，本地历史永久保留、不清理）")
                    .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                Spacer()
            }
            if !account.lastSync.isEmpty || !account.lastError.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: account.lastError.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.system(size: 10))
                        .foregroundStyle(account.lastError.isEmpty ? DSColor.success : DSColor.warning)
                    Text(account.lastError.isEmpty ? "上次同步 \(account.lastSync)" : "上次失败：\(account.lastError)")
                        .font(DSFont.micro)
                        .foregroundStyle(DSColor.textTertiary)
                        .lineLimit(2)
                    Spacer()
                }
            }
        }
    }

    private var testSection: some View {
        Group {
            if !testLines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(testLines) { line in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: line.isHint ? "info.circle" : (line.ok ? "checkmark.circle.fill" : "xmark.circle.fill"))
                                .font(.system(size: 11))
                                .foregroundStyle(line.isHint ? DSColor.textMuted : (line.ok ? DSColor.success : DSColor.danger))
                            Text(line.text)
                                .font(line.isHint ? DSFont.micro : DSFont.caption)
                                .foregroundStyle(line.isHint ? DSColor.textTertiary : (line.ok ? DSColor.textSecondary : DSColor.dangerText))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous)
                    .fill(testLines.allSatisfy { $0.ok } ? DSColor.successSoft : DSColor.surfaceAlt))
            }
        }
    }

    // MARK: 小组件

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(DSFont.captionStrong).foregroundStyle(DSColor.textMuted)
            content()
        }
    }

    private func fieldRow<C: View>(_ label: String, _ content: C) -> some View {
        HStack(spacing: 10) {
            Text(label).font(DSFont.caption).foregroundStyle(DSColor.textSecondary).frame(width: 66, alignment: .leading)
            content
        }
    }

    private func hint(_ text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(DSColor.textTertiary)
            Text(text).font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.leading, 76)
    }

    private var imapTLSBinding: Binding<Bool> {
        Binding(get: { account.imapTLS == 1 },
                set: { on in
                    account.imapTLS = on ? 1 : 0
                    if on && account.imapPort == 143 { account.imapPort = 993 }
                    if !on && account.imapPort == 993 { account.imapPort = 143 }
                })
    }

    private var smtpTLSBinding: Binding<Bool> {
        Binding(get: { account.smtpTLS == 1 },
                set: { on in
                    account.smtpTLS = on ? 1 : 0
                    if on && account.smtpPort == 25 { account.smtpPort = 465 }
                    if !on && account.smtpPort == 465 { account.smtpPort = 25 }
                })
    }

    // MARK: 数据

    private func setup() {
        if account.imapPass.isEmpty && account.smtpPass.isEmpty {
            authCode = ""
        } else {
            authCode = account.imapPass.isEmpty ? account.smtpPass : account.imapPass
        }
        advanced = !account.smtpPass.isEmpty && account.smtpPass != account.imapPass
        if account.imapHost.isEmpty, let p = preset { applyPreset(account.provider) }
        // 自动化验收：--auto-test 进来直接跑一次连接测试，方便截图核对排查建议
        if CommandLine.arguments.contains("--auto-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { runTest() }
        }
    }

    private func applyPreset(_ provider: String) {
        guard let p = MailPresets.of(provider) else { return }
        if account.displayName.isEmpty || MailPresets.all.contains(where: { $0.name == account.displayName }) {
            account.displayName = p.name
        }
        account.imapHost = p.imapHost
        account.imapPort = p.imapPort
        account.imapTLS = 1
        account.smtpHost = p.smtpHost
        account.smtpPort = p.smtpPort
        account.smtpTLS = 1
        testLines = []
    }

    private func draft() -> MailAccount {
        var a = account
        a.address = a.address.trimmingCharacters(in: .whitespacesAndNewlines)
        a.imapHost = a.imapHost.trimmingCharacters(in: .whitespacesAndNewlines)
        a.smtpHost = a.smtpHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.imapPass.isEmpty || !advanced { a.imapPass = authCode }
        if a.smtpPass.isEmpty { a.smtpPass = authCode }
        if a.displayName.isEmpty { a.displayName = a.provider + " 邮箱" }
        return a
    }

    private func runTest() {
        let a = draft()
        guard a.address.contains("@") else { message = "请先填写邮箱地址"; return }
        testing = true
        testLines = []
        message = ""
        Task {
            let lines = await MailService.test(a)
            testLines = lines
            testing = false
            message = lines.allSatisfy { $0.ok } ? "✅ 收发通道都通了" : "有检查未通过，见下方结果"
            withAnimation { testScroll?.scrollTo("testResult", anchor: .bottom) }
        }
    }

    private func save() {
        var a = draft()
        guard a.address.contains("@") else { message = "邮箱地址格式不对"; return }
        if !advanced { a.smtpPass = authCode }
        if a.imapPass.isEmpty { a.imapPass = authCode }
        store.saveMailAccount(a)
        dismiss()
    }
}
