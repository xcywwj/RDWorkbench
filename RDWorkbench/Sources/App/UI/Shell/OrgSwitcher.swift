import SwiftUI

// 侧边栏顶部的「工作空间」切换器：个人 / 单位（可多个）。
//
// 交互：点开菜单直接切换空间；「新建单位」「管理空间」走 sheet。
// 切换后 Store 会重载所有按空间隔离的数据（项目/任务/汇报/会议/日程/沟通/招聘/Git/服务器/AI 会话与记忆），
// 邮箱与邮件值守不隔离，切过去仍是同一套邮箱。
//
// 维护注意：这里是空间入口的唯一位置；新建成功后马上切过去，避免用户以为没生效。

struct OrgSwitcher: View {
    /// v3 图标坞底部头像（外观完全按设计稿 dock-avatar，点开仍是工作空间切换）。
    enum Style { case sidebar, dockAvatar }
    var style: Style = .sidebar

    @EnvironmentObject var app: AppState
    @State private var showPicker = false
    @State private var showCreate = false
    @State private var showManage = false

    private var store: Store { app.store }
    private var current: OrgItem? { store.currentOrg }

    var body: some View {
        Group {
            switch style {
            case .sidebar:
                Button { showPicker.toggle() } label: { sidebarLabel }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
                    .padding(.bottom, 12)
            case .dockAvatar:
                Button { showPicker.toggle() } label: { dockAvatarLabel }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换工作空间")
            }
        }
        .help("切换工作空间：个人 / 单位")
        .onAppear {
            // 截图/验收入口：--open-org-manage 直接打开空间管理
            if CommandLine.arguments.contains("--open-org-manage") { showManage = true }
        }
        .popover(isPresented: $showPicker, arrowEdge: .bottom) {
            picker
        }
        .sheet(isPresented: $showCreate) {
            OrgEditorSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $showManage) {
            OrgManageSheet()
                .environmentObject(app)
        }
    }

    private var sidebarLabel: some View {
        HStack(spacing: 9) {
            Text(String((current?.name ?? "个人").prefix(1)))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(DSColor.primaryHover)
                .frame(width: 24, height: 24)
                .background(DSColor.primarySoft)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(current?.name ?? "个人空间")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DSColor.ink)
                    .lineLimit(1)
                Text(current?.isPersonal == true ? "本地工作区" : "单位工作区")
                    .font(.system(size: 10))
                    .foregroundStyle(DSColor.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(DSColor.textFaint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.62))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DSColor.line, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    private var dockAvatarLabel: some View {
        Text("熊")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(
                LinearGradient(colors: [V3Color.brandAccent, V3Color.brand],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Circle()
            )
            .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 2))
            .shadow(color: V3Color.brand.opacity(0.20), radius: 6, x: 0, y: 4)
            .contentShape(Circle())
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("工作空间")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DSColor.textTertiary)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 2)
            ForEach(store.orgs.filter { $0.enabled == 1 }) { org in
                Button {
                    store.switchOrg(org.id)
                    showPicker = false
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: org.icon)
                            .font(.system(size: 12))
                            .foregroundStyle(org.id == store.currentOrgId ? DSColor.primary : DSColor.textMuted)
                            .frame(width: 16)
                        Text(org.name).font(.system(size: 12.5)).foregroundStyle(DSColor.text)
                        DSTag(text: org.isPersonal ? "个人空间" : "单位", tone: org.isPersonal ? .info : .neutral)
                        Spacer(minLength: 8)
                        if org.id == store.currentOrgId {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DSColor.primary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider().padding(.vertical, 4)
            Button {
                closeAndOpen(create: true)
            } label: {
                Label("新建单位…", systemImage: "plus.circle")
                    .font(.system(size: 12.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                closeAndOpen(create: false)
            } label: {
                Label("管理空间…", systemImage: "slider.horizontal.3")
                    .font(.system(size: 12.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(width: 260)
    }

    /// popover 与 sheet 同时切换会丢一个，先关 popover 再开 sheet
    private func closeAndOpen(create: Bool) {
        showPicker = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if create { showCreate = true } else { showManage = true }
        }
    }
}

// MARK: - 新建空间

struct OrgEditorSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var kind = "company"
    @State private var note = ""

    private var store: Store { app.store }

    var body: some View {
        VStack(spacing: 0) {
            Text("新建工作空间").font(DSFont.h3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                FormRow("名称") { TextField("如：某某科技 / 新公司", text: $name).wbTextField() }
                FormRow("类型") {
                    Picker("", selection: $kind) {
                        Text("单位").tag("company")
                        Text("个人").tag("personal")
                    }.pickerStyle(.segmented)
                }
                FormRowVertical("备注") {
                    TextField("可选：入职时间、岗位等", text: $note).wbTextField()
                }
                Text(kind == "personal"
                     ? "个人空间用来放你自己的工作台：个人项目、个人仓库、个人服务器。"
                     : "单位空间的数据与个人空间完全隔离：项目、任务、日报、Git、服务器、AI 会话与记忆都各算各的；邮箱仍共用。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Spacer(minLength: 0)
            Divider()
            HStack {
                Button("取消") { dismiss() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button("创建并切换") {
                    let id = store.saveOrg(name: name, kind: kind, note: note)
                    guard id > 0 else { return }
                    store.switchOrg(id)
                    dismiss()
                }
                .buttonStyle(.dsPrimary)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(20)
        }
        .frame(width: 520, height: 380)
        .background(DSColor.surface)
    }
}

// MARK: - 管理空间

struct OrgManageSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var renameTarget: OrgItem?
    @State private var renameText = ""
    @State private var archiveTarget: OrgItem?

    private var store: Store { app.store }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("管理空间").font(DSFont.h3)
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(.dsSecondary).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.orgs) { org in
                        row(org)
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 620, height: 480)
        .background(DSColor.surface)
        .alert("重命名空间", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("名称", text: $renameText)
            Button("保存") {
                if let t = renameTarget { store.renameOrg(t.id, name: renameText) }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        } message: {
            Text("只改显示名称，数据不动。")
        }
        .confirmationDialog("隐藏空间「\(archiveTarget?.name ?? "")」？", isPresented: Binding(
            get: { archiveTarget != nil },
            set: { if !$0 { archiveTarget = nil } }
        )) {
            Button("隐藏", role: .destructive) {
                if let t = archiveTarget { store.setOrgEnabled(t.id, false) }
                archiveTarget = nil
            }
            Button("取消", role: .cancel) { archiveTarget = nil }
        } message: {
            Text("只是从切换菜单里隐藏，数据全部保留；需要时可在本页恢复。")
        }
    }

    private func row(_ org: OrgItem) -> some View {
        let counts = store.orgDataCounts(org.id)
        let isCurrent = org.id == store.currentOrgId
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: org.icon)
                .font(.system(size: 13))
                .foregroundStyle(org.enabled == 1 ? DSColor.primary : DSColor.textTertiary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(org.name).font(DSFont.bodyStrong).foregroundStyle(DSColor.text)
                    DSTag(text: org.isPersonal ? "个人空间" : "单位", tone: org.isPersonal ? .info : .primary)
                    if isCurrent { DSTag(text: "当前", tone: .success) }
                    if org.enabled == 0 { DSTag(text: "已隐藏", tone: .neutral) }
                }
                Text("\(counts.projects) 项目 · \(counts.tasks) 任务 · \(counts.repos) 仓库 · \(counts.servers) 服务器 · \(counts.reports) 份汇报")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                if !org.note.isEmpty {
                    Text(org.note).font(DSFont.micro).foregroundStyle(DSColor.textMuted)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if !isCurrent, org.enabled == 1 {
                    Button("切换") { store.switchOrg(org.id) }.buttonStyle(.dsSecondary)
                }
                Button("重命名") {
                    renameText = org.name
                    renameTarget = org
                }
                .buttonStyle(.dsSecondary)
                if !org.isPersonal {
                    if org.enabled == 1 {
                        Button("隐藏") { archiveTarget = org }.buttonStyle(.dsSecondary)
                    } else {
                        Button("恢复") { store.setOrgEnabled(org.id, true) }.buttonStyle(.dsSecondary)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surfaceAlt)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
