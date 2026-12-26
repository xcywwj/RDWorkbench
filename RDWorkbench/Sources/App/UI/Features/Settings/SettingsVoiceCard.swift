import SwiftUI
import AppKit
import Speech
import AVFoundation

// 设置页「语音识别与麦克风」卡片：会议纪要的录音转写依赖这两项系统权限。
// 数据来源：SFSpeechRecognizer / AVCaptureDevice 的实时授权状态，本卡片不落库。
// 维护注意：macOS 每项权限只弹一次系统框，被拒过就不会再弹，所以这里必须常驻显示状态，
//          并给「深链到系统设置」的按钮；若怎么都不弹，是 TCC 里留了旧拒绝记录（详见下方注释）。

// MARK: - 语音识别与麦克风权限卡（会议纪要的录音转写依赖这两项系统权限）
//
// 说明：macOS 每个权限只弹一次系统框；如果之前在缺 Info.plist 描述的版本上
// 请求过，TCC 里会留下"拒绝"记录且不再弹框。这里提供三件事：
//   ① 实时显示两项权限状态；② 主动再请求一次；③ 深链直达对应的系统设置面板。
// 若怎么都不弹，换一个 build.sh 里的 CFBundleIdentifier（系统视为新应用，授权状态归零），
// 或在终端执行（旧 ID）：
//   tccutil reset SpeechRecognition local.workbench.rd.mac
//   tccutil reset Microphone local.workbench.rd.mac
// 然后回来点「请求权限」即可重新弹系统框。



struct VoicePermissionCard: View {
    @State private var speechStatus = ""
    @State private var micStatus = ""
    @State private var message = ""

    var body: some View {
        V3SettingsCard("语音识别与麦克风", subtitle: "会议纪要 · 录音转文字需要这两项权限") {
                VStack(spacing: 0) {
                    V3InfoRow("语音识别", speechStatus)
                    Divider().overlay(DSColor.divider)
                    V3InfoRow("麦克风", micStatus)
                }

                HStack(spacing: 10) {
                    V3Button("请求权限", kind: .primary) { requestAll() }
                    V3Button("语音识别设置", kind: .secondary) { openPrivacy("Privacy_SpeechRecognition") }
                    V3Button("麦克风设置", kind: .secondary) { openPrivacy("Privacy_Microphone") }
                    Spacer(minLength: 0)
                }

                if !message.isEmpty {
                    Text(message)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speechStatus = "✅ 已授权"
        case .denied: speechStatus = "❌ 已拒绝（去系统设置手动开）"
        case .restricted: speechStatus = "❌ 受系统限制"
        case .notDetermined: speechStatus = "尚未请求（点「请求权限」会弹系统框）"
        @unknown default: speechStatus = "未知"
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micStatus = "✅ 已授权"
        case .denied: micStatus = "❌ 已拒绝（去系统设置手动开）"
        case .restricted: micStatus = "❌ 受系统限制"
        case .notDetermined: micStatus = "尚未请求（点「请求权限」会弹系统框）"
        @unknown default: micStatus = "未知"
        }
    }

    private func requestAll() {
        message = ""
        SFSpeechRecognizer.requestAuthorization { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async {
                    refresh()
                    let ok = SFSpeechRecognizer.authorizationStatus() == .authorized &&
                             AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                    message = ok
                        ? "✅ 两项权限都已就绪，到「会议纪要」页即可录音转写"
                        : "仍未授权。macOS 每项权限只弹一次框：如果没弹出，说明之前被拒过，请点上面的按钮到系统设置手动开启"
                }
            }
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
