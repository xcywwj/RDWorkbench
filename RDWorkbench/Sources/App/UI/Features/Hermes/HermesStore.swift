// Hermes 原生面板的状态中心：会话、消息、流式事件、审批、定时任务。
//
// 定位：App 只做 Hermes API 的前端，不在这里实现 agent 逻辑。
// 维护注意：
// - 流式走 /v1/runs/{id}/events（SSE），事件名与字段见 HermesAPIClient；
// - 审批必须回传 request_id（如果事件带），否则服务端会拒绝；
// - 会话/任务列表在操作后重新拉取，保证与服务端一致。

import Foundation
import SwiftUI

@MainActor
final class HermesStore: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case chat = "会话"
        case jobs = "定时"

        var id: String { rawValue }
    }

    @Published var tab: Tab = .chat
    @Published var sessions: [HermesSession] = []
    /// 当前工作空间：会话标题带「【空间】」前缀，列表按前缀过滤，个人与单位各聊各的
    var orgName = "个人"
    var orgIsPersonal = true
    private var orgTag: String { "【\(orgName)】" }
    @Published var activeSessionID: String?
    @Published var messages: [HermesMessage] = []
    @Published var jobs: [HermesJob] = []

    @Published var streamingText = ""
    @Published var toolLines: [String] = []
    @Published var running = false
    @Published var pendingApproval: HermesEvent?
    @Published var errorText: String?
    @Published var loaded = false
    @Published var loadingJobs = false
    @Published var gatewayDown = false
    @Published var startingGateway = false

    private let api = HermesAPIClient.shared
    private var currentRunID: String?

    init() {
        if CommandLine.arguments.contains("--hermes-jobs") { tab = .jobs }
    }
    private var streamTask: Task<Void, Never>?

    var apiKeyMissing: Bool { !api.isConfigured }
    var activeSession: HermesSession? {
        sessions.first { $0.id == activeSessionID }
    }

    // MARK: 加载

    func load() async {
        guard !loaded else { return }
        loaded = true
        guard !apiKeyMissing else { return }
        if !(await api.healthy()) {
            gatewayDown = true
        }
        await loadSessions()
        if tab == .jobs {
            await loadJobs()
        } else if let first = sessions.first {
            await open(first)
        }
    }

    /// 网关健康检查：掉线时 UI 显示「启动 Hermes」，不自动反复拉起。
    func refreshHealth() async {
        guard !apiKeyMissing else { return }
        gatewayDown = !(await api.healthy())
    }

    func startGateway() {
        guard !startingGateway else { return }
        startingGateway = true
        Task { [weak self] in
            guard let self else { return }
            let binary = "\(NSHomeDirectory())/.local/bin/hermes"
            if FileManager.default.isExecutableFile(atPath: binary) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = ["gateway", "start"]
                var environment = ProcessInfo.processInfo.environment
                environment["HOME"] = NSHomeDirectory()
                environment["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                process.environment = environment
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try? process.run()
            }
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if await self.api.healthy() {
                    self.gatewayDown = false
                    self.startingGateway = false
                    await self.loadSessions()
                    await self.loadJobs()
                    return
                }
            }
            self.gatewayDown = true
            self.startingGateway = false
            self.errorText = "Hermes 网关没有在 20 秒内启动。可在终端运行 hermes gateway start 查看原因。"
        }
    }

    func loadSessions() async {
        do {
            let all = try await api.sessions()
            sessions = all.filter { belongsToCurrentOrg($0) }
            if activeSessionID == nil || !sessions.contains(where: { $0.id == activeSessionID }) {
                activeSessionID = sessions.first?.id
                messages = []
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// 会话归属：标题带当前空间前缀即属于该空间；个人空间兼容没有前缀的历史会话
    private func belongsToCurrentOrg(_ s: HermesSession) -> Bool {
        let title = s.title ?? ""
        if title.hasPrefix(orgTag) { return true }
        return orgIsPersonal && !title.hasPrefix("【")
    }

    /// 切换工作空间：清空当前会话视图，只列当前空间的会话
    func applyOrg(name: String, isPersonal: Bool) async {
        guard name != orgName || isPersonal != orgIsPersonal else { return }
        orgName = name
        orgIsPersonal = isPersonal
        activeSessionID = nil
        messages = []
        streamingText = ""
        toolLines = []
        await loadSessions()
    }

    func newSession() async {
        do {
            let session = try await api.createSession(title: "\(orgTag)新对话")
            sessions.insert(session, at: 0)
            activeSessionID = session.id
            messages = []
            streamingText = ""
            toolLines = []
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    func rename(_ session: HermesSession, to title: String) async {
        var trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix(orgTag) { trimmed = orgTag + trimmed }
        guard !trimmed.isEmpty else { return }
        do {
            let updated = try await api.renameSession(session.id, title: trimmed)
            if let index = sessions.firstIndex(where: { $0.id == updated.id }) {
                sessions[index] = updated
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func delete(_ session: HermesSession) async {
        do {
            try await api.deleteSession(session.id)
            sessions.removeAll { $0.id == session.id }
            if activeSessionID == session.id {
                activeSessionID = sessions.first?.id
                messages = []
                if let next = sessions.first { await open(next) }
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func open(_ session: HermesSession) async {
        guard !running else { return }
        activeSessionID = session.id
        streamingText = ""
        toolLines = []
        pendingApproval = nil
        do {
            messages = try await api.messages(sessionID: session.id)
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: 对话

    func send(_ text: String) {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !running else { return }
        errorText = nil
        running = true
        streamingText = ""
        toolLines = []
        pendingApproval = nil

        messages.append(HermesMessage(
            id: -Int64(Date().timeIntervalSince1970 * 1000),
            role: "user", content: input,
            timestamp: Date().timeIntervalSince1970,
            toolName: nil, displayKind: nil))

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let sessionID: String
                if let existing = self.activeSessionID {
                    sessionID = existing
                } else {
                    let created = try await self.api.createSession(title: "\(self.orgTag)\(String(input.prefix(20)))")
                    self.sessions.insert(created, at: 0)
                    self.activeSessionID = created.id
                    sessionID = created.id
                }
                let runID = try await self.api.createRun(input: input, sessionID: sessionID)
                self.currentRunID = runID
                for try await event in self.api.runEvents(runID: runID) {
                    self.handle(event)
                }
                self.finishRun()
            } catch is CancellationError {
                self.finishRun()
            } catch {
                if Task.isCancelled {
                    self.finishRun()
                    return
                }
                self.errorText = error.localizedDescription
                self.finishRun()
            }
        }
    }

    func stop() {
        guard let runID = currentRunID else { return }
        Task { await api.stopRun(runID) }
        streamTask?.cancel()
    }

    func approve(_ choice: String) {
        guard let runID = currentRunID, let approval = pendingApproval else { return }
        Task {
            do {
                try await api.approve(runID: runID, choice: choice, requestID: approval.requestId)
                pendingApproval = nil
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func handle(_ event: HermesEvent) {
        switch event.event {
        case "message.delta":
            if let delta = event.delta { streamingText += delta }
        case "message.interim":
            if let delta = event.delta { streamingText += delta }
        case "tool.started":
            toolLines.append("🔧 \(event.tool ?? "工具") \(event.preview ?? "")")
        case "tool.completed":
            let mark = event.error == true ? "⚠️" : "✅"
            toolLines.append("\(mark) \(event.tool ?? "工具") \(event.preview ?? "")")
        case "approval.request":
            pendingApproval = event
        case "run.completed":
            if let output = event.output, !output.isEmpty {
                streamingText = output
            }
        case "run.failed", "run.cancelled", "run.interrupted":
            if let output = event.output, !output.isEmpty {
                errorText = output
            }
        default:
            break
        }
    }

    private func finishRun() {
        running = false
        currentRunID = nil
        let final = streamingText
        streamingText = ""
        if !final.isEmpty {
            messages.append(HermesMessage(
                id: -Int64(Date().timeIntervalSince1970 * 1000) - 1,
                role: "assistant", content: final,
                timestamp: Date().timeIntervalSince1970,
                toolName: nil, displayKind: nil))
        }
        Task { await reloadAfterRun() }
    }

    private func reloadAfterRun() async {
        guard let sessionID = activeSessionID else { return }
        if let fresh = try? await api.messages(sessionID: sessionID) {
            messages = fresh
        }
        if let list = try? await api.sessions() {
            sessions = list.filter { belongsToCurrentOrg($0) }
        }
    }

    // MARK: 定时

    func loadJobs() async {
        guard !apiKeyMissing else { return }
        loadingJobs = true
        defer { loadingJobs = false }
        do {
            jobs = try await api.jobs()
        } catch {
            errorText = error.localizedDescription
        }
    }

    func createJob(name: String, schedule: String, prompt: String) async -> Bool {
        do {
            let job = try await api.createJob(name: name, schedule: schedule, prompt: prompt)
            jobs.insert(job, at: 0)
            return true
        } catch {
            errorText = error.localizedDescription
            return false
        }
    }

    func toggleJob(_ job: HermesJob) async {
        do {
            try await api.jobAction(job.id, job.isPaused ? "resume" : "pause")
            await loadJobs()
        } catch {
            errorText = error.localizedDescription
        }
    }

    func runJobNow(_ job: HermesJob) async {
        do {
            try await api.jobAction(job.id, "run")
            await loadJobs()
        } catch {
            errorText = error.localizedDescription
        }
    }

    func deleteJob(_ job: HermesJob) async {
        do {
            try await api.deleteJob(job.id)
            jobs.removeAll { $0.id == job.id }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
