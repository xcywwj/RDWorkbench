// 会议录音转文字：基于系统 Speech 框架（免费，中文识别，部分机型支持完全离线）。
// macOS 无 AVAudioSession，麦克风权限走 AVCaptureDevice，采集直接用 AVAudioEngine 输入节点。
// 转写结果实时写入 transcript，由调用方填入纪要编辑框。
//
// 分层：Service/AI 里的系统能力封装，不依赖业务模型；Talk / 会议纪要页各持一个实例。
// 维护注意：权限被拒时的提示必须写清去「系统设置 → 隐私与安全性」开哪一项，
// 这是用户唯一能自救的地方；tap 回调跑在音频线程，只能追加给局部 request，别碰 @Published。

import Foundation
import Speech
import AVFoundation

@MainActor
final class SpeechTranscriber: ObservableObject {
    @Published var isRecording = false
    @Published var transcript = ""
    @Published var status = ""

    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    /// 是否装过 tap：没装过就绝不能碰 inputNode——在无输入设备的机器上
    /// inputNode 会同步等 AVAudioIOUnit 初始化，主线程直接死锁。
    private var tapInstalled = false

    static func isSupported() -> Bool {
        SFSpeechRecognizer.authorizationStatus() != .restricted
    }

    func reset() {
        stop()
        transcript = ""
        status = ""
    }

    func toggle() {
        if isRecording { stop() } else { start() }
    }

    func start() {
        guard Self.isSupported() else {
            status = "此设备不支持语音识别"; return
        }
        transcript = ""
        status = "请求权限…"
        SFSpeechRecognizer.requestAuthorization { [weak self] auth in
            Task { @MainActor in
                guard let self else { return }
                guard auth == .authorized else {
                    self.status = "未授权「语音识别」，请到 系统设置 → 隐私与安全性 里允许"
                    return
                }
                switch AVCaptureDevice.authorizationStatus(for: .audio) {
                case .authorized:
                    self.beginSession()
                case .notDetermined:
                    AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
                        Task { @MainActor in
                            guard let self else { return }
                            if ok { self.beginSession() }
                            else { self.status = "未授权「麦克风」，请到 系统设置 → 隐私与安全性 里允许" }
                        }
                    }
                default:
                    self.status = "未授权「麦克风」，请到 系统设置 → 隐私与安全性 里允许"
                }
            }
        }
    }

    private func beginSession() {
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
        guard let recognizer, recognizer.isAvailable else {
            status = "中文识别器不可用（可能正在下载语音资源，稍后再试）"
            return
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true   // 完全离线，不联网
        }
        request = req

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            request = nil
            status = "拿不到麦克风输入。常见原因：麦克风权限失效（重新打包后签名变化，需到 系统设置 → 隐私与安全性 → 麦克风 重新允许），或没有可用的输入设备"
            return
        }
        // 防御：上次异常退出可能残留 tap / running 状态，先清干净再装
        input.removeTap(onBus: 0)
        if audioEngine.isRunning { audioEngine.stop() }
        // tap 回调跑在音频线程：直接持有局部 req 追加，不经过 MainActor 对象，避免跨线程访问
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            req.append(buffer)
        }
        tapInstalled = true
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            input.removeTap(onBus: 0)
            request = nil
            status = "录音启动失败：\(error.localizedDescription)。多为麦克风权限或输入设备问题，到 系统设置 → 隐私与安全性 → 麦克风 重新允许后重试"
            return
        }

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    self.status = "正在转写… 已识别 \(self.transcript.count) 字"
                }
                if error != nil || (result?.isFinal ?? false) {
                    self.stopEngine()
                    if error != nil { self.status = "转写中断：\(error!.localizedDescription)" }
                    else { self.status = "已停止，共 \(self.transcript.count) 字，可直接编辑" }
                }
            }
        }
        isRecording = true
        status = recognizer.supportsOnDeviceRecognition ? "录音中（离线转写）…" : "录音中…"
    }

    func stop() {
        request?.endAudio()
        task?.finish()
        stopEngine()
    }

    private func stopEngine() {
        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        isRecording = false
    }
}
