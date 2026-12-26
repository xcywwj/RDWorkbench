import SwiftUI
import AppKit

// 设置页「7×24 常驻」卡片：防睡眠 + 开机自启/崩溃看护（LaunchAgent）。
// 数据来源：PowerGuard（meta: power_guard_enabled）、ResidentGuard（~/Library/LaunchAgents/*.plist + launchctl）。
// 视觉：v3 设置行（V3SetRow + V3SetSwitch），与 /tmp/v3_pages/settings.html 的 .set-row 一致。
// 维护注意：
//   · 「防睡眠」只防系统闲置睡眠，合盖仍会睡——文案不要写「永不睡眠」。
//   · 「常驻看护」装的是 LaunchAgent；若当前进程不是 launchd 拉起的，本次运行还没被看护，
//     需要重启一次，所以提供「立即纳入看护」（退出应用，由 launchd 拉新进程）。
//   · 「关闭常驻」只 disable + 删 plist，不杀当前进程（否则点一下应用就没了）。

struct ResidentCard: View {
    @State private var powerOn = PowerGuard.shared.isEnabled
    @State private var guardInstalled = ResidentGuard.isInstalled
    // 注意：ResidentGuard.isLoaded / statusText() 会同步跑 launchctl（waitUntilExit）。
    // 若把它们放在 @State 初始值或 body 里，会在 SwiftUI 图更新期间重入 RunLoop 触发
    // AttributeGraph precondition 崩溃（设置页 2026-12-19 实测 EXC_CRASH/SIGABRT）。
    // 所以这里先用占位值，onAppear 的 refresh() 里再读真实状态。
    @State private var guardLoaded = false
    @State private var guardStatusText = ""
    @State private var message = ""

    var body: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader("7×24 常驻", subtitle: "开机自启 · 崩溃拉起 · 防睡眠（合盖仍会睡）")
                VStack(alignment: .leading, spacing: 0) {
                    // 防睡眠
                    V3SetRow("防止系统闲置睡眠", desc: PowerGuard.shared.statusText) {
                        V3SetSwitch(isOn: $powerOn)
                            .onChange(of: powerOn) { on in
                                PowerGuard.shared.setEnabled(on)
                                message = on ? "已开启防睡眠：系统闲置时不会睡（合盖仍会睡）" : "已关闭防睡眠"
                            }
                    }

                    // 常驻看护（launchd）
                    V3SetRow("开机自启与崩溃看护", desc: guardStatusText) {
                        HStack(spacing: 8) {
                            if guardInstalled {
                                V3Button("立即纳入看护", kind: .primary) { relaunchIntoGuard() }
                                V3Button("关闭常驻", kind: .secondary) { deactivateGuard() }
                            } else {
                                V3Button("开启常驻", kind: .primary) { installGuard() }
                            }
                            V3Button("刷新", kind: .secondary) { refresh() }
                        }
                    }

                    VStack(spacing: 0) {
                        V3InfoRow("配置文件", ResidentGuard.launchAgentURL.path)
                        Rectangle().fill(V3Color.line).frame(height: 1)
                        V3InfoRow("launchd 状态", guardLoaded ? "已装载（受 launchd 托管）" : "未装载")
                        Rectangle().fill(V3Color.line).frame(height: 1)
                        V3InfoRow("守护日志", ResidentGuard.logDir.appendingPathComponent("guardian.out.log").path)
                    }

                    if !message.isEmpty {
                        Text(message)
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }

                    Text("常驻只负责「让应用一直在」。定时收信 / 值守 / 飞书的开关在别的卡片里。")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        powerOn = PowerGuard.shared.isEnabled
        guardInstalled = ResidentGuard.isInstalled
        guardLoaded = ResidentGuard.isLoaded
        guardStatusText = ResidentGuard.statusText()
    }

    private func installGuard() {
        do {
            try ResidentGuard.install()
            message = "✅ 已写入开机自启与看护。点「立即纳入看护」重启一次应用，本次运行也会被看护。"
            refresh()
        } catch {
            message = "❌ \(error.localizedDescription)"
        }
    }

    private func deactivateGuard() {
        ResidentGuard.deactivate()
        message = "已关闭常驻：当前应用继续运行，但崩溃 / 重启后不会再自动拉起。"
        refresh()
    }

    private func relaunchIntoGuard() {
        ResidentGuard.relaunchIntoGuardian()
        // 先让 launchd 接手（脚本 sleep 1 后 kickstart），再退出当前进程
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApplication.shared.terminate(nil)
        }
    }
}
