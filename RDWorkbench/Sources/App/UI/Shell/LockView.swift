// 锁屏页：首次使用设解锁口令，之后每次自动锁定 / 手动锁定都回到这里。
//
// 分层位置：UI/Shell 的入口级视图，由 RootView 按 app.lockEnabled && !app.unlocked 决定显示；
// 只做输入与校验交互，口令比对、空闲计时、锁屏开关都在 AppState / Security 里。
// 维护注意：「N 分钟无操作自动锁定」的文案取自 app.idleMinutes，计时逻辑在 AppState.checkIdle；
// 口令只走 Security（加盐哈希），这里不打印、不落库；首次设置与日常解锁共用 submit()，改校验两条都要过。

import SwiftUI
import AppKit

struct LockView: View {
    @EnvironmentObject var app: AppState
    @State private var password = ""
    @State private var confirm = ""
    @State private var error = ""
    @State private var showPassword = false

    var body: some View {
        ZStack {
            DSColor.bg.ignoresSafeArea()
            RadialGradient(colors: [DSColor.primary.opacity(0.14), DSColor.bg.opacity(0)],
                           center: .top, startRadius: 8, endRadius: 520)
                .ignoresSafeArea()

            VStack(spacing: 22) {
                // 标识（真实 logo）
                BrandLogo(size: 58)
                    .dsShadow(DSShadow.primaryButton())

                VStack(spacing: 5) {
                    Text("研发管理工作台")
                        .font(DSFont.h1)
                        .foregroundStyle(DSColor.text)
                    Text(app.hasPassword ? "请输入解锁密码" : "首次使用，请设置解锁密码（至少 6 位）")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textMuted)
                }

                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        // AppKit 原生输入框：点击聚焦由 AppKit 处理；切换明文必须换 .id 强制重建控件——
                        // 同一个 NSTextField 不能就地换成 NSSecureTextField
                        PasswordInput(text: $password,
                                      placeholder: "密码",
                                      isSecure: !showPassword,
                                      autofocus: true,
                                      onSubmit: { submit() })
                            .frame(maxWidth: .infinity)
                            .id("pw-\(showPassword)")

                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .foregroundStyle(DSColor.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .help(showPassword ? "隐藏密码" : "显示密码")
                    }
                    .dsField(invalid: !error.isEmpty, height: 38)

                    if !app.hasPassword {
                        PasswordInput(text: $confirm,
                                      placeholder: "确认密码",
                                      isSecure: true,
                                      onSubmit: { submit() })
                            .frame(maxWidth: .infinity)
                            .dsField(height: 38)
                    }

                    if !error.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 11))
                            Text(error).font(DSFont.caption)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(DSColor.dangerText)
                    }

                    Button {
                        submit()
                    } label: {
                        Text(app.hasPassword ? "解锁进入" : "设置并进入")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.dsPrimary)
                    .padding(.top, 2)
                }
                .frame(width: 320)

                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 10))
                    Text("数据保存在本机 SQLite · \(app.idleMinutes) 分钟无操作自动锁定")
                        .font(DSFont.micro)
                }
                .foregroundStyle(DSColor.textTertiary)
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 38)
            .background(DSColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.banner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.banner, style: .continuous)
                    .stroke(DSColor.borderSoft, lineWidth: 1)
            )
            .dsShadow(DSShadow.overlay())
            .onAppear {
                // 确保窗口激活，让 AppKit 输入框立即能接收键盘事件
                // （冷启动或刚从后台切回来时，窗口未激活会出现「打字没反应」）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    /// 两条路径共用：还没设过口令 → 首次设置（长度 + 两次一致）；已有口令 → 日常解锁（错了清空输入）。
    private func submit() {
        error = ""
        if !app.hasPassword {
            guard password.count >= 6 else { error = "密码至少 6 位"; return }
            guard password == confirm else { error = "两次输入的密码不一致"; return }
            Security.setPassword(password)
            app.hasPassword = true
            _ = app.unlock(password: password)
        } else {
            guard !password.isEmpty else { error = "请输入密码"; return }
            // 密码错误时清空输入框：避免用户反复敲回车试同一个错密码，也符合系统锁屏习惯
            if !app.unlock(password: password) {
                error = "密码错误"
                password = ""
            }
        }
    }
}
