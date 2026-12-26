// Hermes 定时任务：列出 / 新建 / 暂停 / 恢复 / 立即运行 / 删除。
//
// 数据来自 Hermes 的 /api/jobs（cron 作业），不写工作台自己的 schedules 表——
// 定时执行由 Hermes gateway 负责，App 关闭也照常跑。

import SwiftUI

struct HermesJobsView: View {
    @ObservedObject var store: HermesStore
    @State private var showingCreate = false
    @State private var pendingDelete: HermesJob?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(DSColor.divider)
            if store.jobs.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.jobs) { job in
                            jobCard(job)
                        }
                    }
                    .padding(20)
                }
            }
        }
        .task { await store.loadJobs() }
        .sheet(isPresented: $showingCreate) {
            HermesJobCreateSheet(store: store)
        }
        .confirmationDialog(
            "删除定时任务「\(pendingDelete?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let job = pendingDelete {
                    Task { await store.deleteJob(job) }
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后不再触发；已经执行过的记录保留在 Hermes 里。")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Text("定时任务")
                .font(DSFont.bodyStrong)
                .foregroundStyle(DSColor.text)
            Text("\(store.jobs.count)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DSColor.textMuted)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(DSColor.surfaceAlt)
                .clipShape(Capsule())
            if store.loadingJobs {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button {
                Task { await store.loadJobs() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .foregroundStyle(DSColor.textSecondary)
            .help("刷新")

            DSButton(title: "新建定时", icon: "plus", kind: .primary, height: 32) {
                showingCreate = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DSColor.surface)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.badge.questionmark")
                .font(.system(size: 28))
                .foregroundStyle(DSColor.textTertiary)
            Text("还没有定时任务")
                .font(DSFont.body)
                .foregroundStyle(DSColor.textMuted)
            Text("例如：每天 09:00 汇总工作台任务与邮件，写进日报")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func jobCard(_ job: HermesJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(job.name)
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DSColor.text)
                stateBadge(job)
                Spacer()
                Button {
                    Task { await store.runJobNow(job) }
                } label: {
                    Label("立即运行", systemImage: "play.fill")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))

                Button {
                    Task { await store.toggleJob(job) }
                } label: {
                    Label(job.isPaused ? "恢复" : "暂停", systemImage: job.isPaused ? "play.circle" : "pause.circle")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))

                Button(role: .destructive) {
                    pendingDelete = job
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(DSColor.dangerText)
                .help("删除")
            }

            HStack(spacing: 14) {
                Label(job.scheduleText, systemImage: "calendar.badge.clock")
                if let next = job.nextRunAt {
                    Text("下次 \(humanDate(next))")
                }
                if let last = job.lastRunAt {
                    Text("上次 \(humanDate(last))\(job.lastStatus.map { " · \($0)" } ?? "")")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(DSColor.textMuted)

            if let prompt = job.prompt, !prompt.isEmpty {
                Text(prompt)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .stroke(DSColor.borderSoft, lineWidth: 1)
        )
    }

    private func stateBadge(_ job: HermesJob) -> some View {
        let text = job.isPaused ? "已暂停" : "运行中"
        let color = job.isPaused ? DSColor.textMuted : DSColor.successText
        return Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(job.isPaused ? DSColor.surfaceAlt : DSColor.successSoft)
            .clipShape(Capsule())
    }

    private func humanDate(_ raw: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: raw)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: raw)
        }
        guard let date else { return raw }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - 新建

private struct HermesJobCreateSheet: View {
    @ObservedObject var store: HermesStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var schedule = "0 9 * * *"
    @State private var prompt = ""
    @State private var saving = false

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !schedule.trimmingCharacters(in: .whitespaces).isEmpty
            && !prompt.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建定时任务")
                .font(DSFont.h3)

            field("名称") {
                TextField("例如：每日工作台汇总", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            field("计划") {
                TextField("0 9 * * *", text: $schedule)
                    .textFieldStyle(.roundedBorder)
                Text("cron 表达式（分 时 日 月 周），也支持 every 2h；每天 09:00 = 0 9 * * *")
                    .font(.system(size: 11))
                    .foregroundStyle(DSColor.textMuted)
            }

            field("Prompt") {
                TextEditor(text: $prompt)
                    .font(DSFont.body)
                    .frame(height: 120)
                    .padding(6)
                    .background(DSColor.surfaceAlt)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(DSColor.border, lineWidth: 1)
                    )
                Text("每次触发时发给 Hermes 的指令；可以直接让它读工作台、写日报。")
                    .font(.system(size: 11))
                    .foregroundStyle(DSColor.textMuted)
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    saving = true
                    Task {
                        let ok = await store.createJob(name: name, schedule: schedule, prompt: prompt)
                        saving = false
                        if ok { dismiss() }
                    }
                } label: {
                    if saving { ProgressView().controlSize(.small) } else { Text("创建") }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave || saving)
            }
        }
        .padding(20)
        .frame(width: 520, height: 460)
    }

    @ViewBuilder
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(DSFont.captionStrong)
                .foregroundStyle(DSColor.textSecondary)
            content()
        }
    }
}
