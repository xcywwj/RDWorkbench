import SwiftUI
import AppKit

// 服务器表单弹窗：主机名 / 地址 / 端口 / 用户、密码或私钥二选一，以及分组、标签与备注。
// 数据来源：Store.saveServer；密码与私钥整段存本机 SQLite，不落文件、不写日志。
// 维护注意：密码和私钥同时填会提示「只填一个」，但保存时优先用密码——这是既有交互，
//          改之前先确认 SSHSession 的认证顺序；私钥必须包含 PRIVATE KEY 标记才放行。

// MARK: - 新增 / 编辑服务器

struct ServerFormSheet: View {
    @Binding var item: ServerItem
    let onSave: (ServerItem) -> Void
    let onCancel: () -> Void

    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(item.id == 0 ? "添加服务器" : "编辑服务器")
                    .font(DSFont.h3)
                    .foregroundStyle(DSColor.text)
                Spacer()
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DSColor.textTertiary)
            }
            .padding(.horizontal, 24)
            .frame(height: 56)
            Rectangle().fill(DSColor.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.lg) {
                    HStack(alignment: .top, spacing: DSSpacing.md) {
                        DSFormField(label: "主机名", required: true, hint: "显示名称，如 api-gateway-01") {
                            TextField("api-gateway-01", text: $item.name).wbTextField()
                        }
                        DSFormField(label: "主机 / IP", required: true, hint: "域名或公网 IP") {
                            TextField("10.0.1.12", text: $item.host).wbTextField()
                        }
                    }
                    HStack(alignment: .top, spacing: DSSpacing.md) {
                        DSFormField(label: "端口", hint: "默认 22") {
                            TextField("22", value: $item.port, format: .number).wbTextField()
                        }
                        DSFormField(label: "登录用户", hint: "如 root / ubuntu") {
                            TextField("root", text: $item.user).wbTextField()
                        }
                    }
                    // 认证方式一：密码（短字符）
                    DSFormField(label: "登录密码", required: false, hint: "短密码，如 12 位；留空则用私钥认证") {
                        SecureField("服务器登录密码", text: $item.password)
                            .textFieldStyle(.plain)
                            .font(DSFont.body)
                            .foregroundStyle(DSColor.text)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(DSColor.surface)
                            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                    .stroke(DSColor.border, lineWidth: 1)
                            )
                    }

                    // 认证方式二：私钥（整段长文本）
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("SSH 私钥")
                                .font(DSFont.captionStrong)
                                .foregroundStyle(DSColor.text)
                            Text("整段粘贴，-----BEGIN OPENSSH PRIVATE KEY----- 开头；与密码二选一")
                                .font(.system(size: 11))
                                .foregroundStyle(DSColor.textTertiary)
                            Spacer()
                            Button("从文件导入…") { importKeyFile() }
                                .buttonStyle(.dsSecondary)
                            if !item.privateKey.isEmpty {
                                Button("清空") { item.privateKey = "" }
                                    .buttonStyle(.dsSecondary)
                            }
                        }

                        ZStack(alignment: .topLeading) {
                            if item.privateKey.isEmpty {
                                Text("-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmU…\n-----END OPENSSH PRIVATE KEY-----")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(DSColor.textTertiary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 11)
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $item.privateKey)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(DSColor.text)
                                .scrollContentBackground(.hidden)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                        .frame(height: 132)
                        .background(DSColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                .stroke(DSColor.border, lineWidth: 1)
                        )

                        if !item.privateKey.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: item.privateKey.contains("PRIVATE KEY") ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(item.privateKey.contains("PRIVATE KEY") ? DSColor.successText : DSColor.warningText)
                                Text("已填入私钥 · \(item.privateKey.split(separator: "\n").count) 行 · \(item.privateKey.count) 字符")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(DSColor.textTertiary)
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: DSSpacing.md) {
                        DSFormField(label: "分组", hint: "如 生产 / 测试 / 数据库") {
                            TextField("生产", text: $item.groupName).wbTextField()
                        }
                        DSFormField(label: "标签", hint: "逗号分隔，如 网关,核心") {
                            TextField("网关,核心", text: $item.tags).wbTextField()
                        }
                    }
                    DSFormField(label: "备注") {
                        TextField("用途、负责人、变更窗口等", text: $item.note, axis: .vertical)
                            .lineLimit(2...4)
                            .wbTextField()
                    }
                    if !error.isEmpty {
                        Text(error).font(DSFont.caption).foregroundStyle(DSColor.dangerText)
                    }
                }
                .padding(24)
            }

            Rectangle().fill(DSColor.divider).frame(height: 1)
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { onCancel() }.buttonStyle(.dsSecondary)
                Button("保存") { save() }.buttonStyle(.dsPrimary)
            }
            .padding(.horizontal, 24)
            .frame(height: 64)
        }
        .frame(width: 680, height: 480)
        .background(DSColor.surface)
    }

    private func importKeyFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.message = "选择私钥文件（id_rsa / id_ed25519 / xxx.pem）"
        panel.prompt = "导入"
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
            item.privateKey = text
        } else {
            error = "读取私钥文件失败：\(url.lastPathComponent)（确认是文本格式私钥）"
        }
    }

    private func save() {
        var v = item
        v.name = v.name.trimmingCharacters(in: .whitespaces)
        v.host = v.host.trimmingCharacters(in: .whitespaces)
        v.user = v.user.trimmingCharacters(in: .whitespaces)
        v.password = v.password.trimmingCharacters(in: .whitespacesAndNewlines)
        v.privateKey = v.privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.user.isEmpty { v.user = "root" }
        if v.port <= 0 { v.port = 22 }
        guard !v.name.isEmpty else { error = "请填写主机名"; return }
        guard !v.host.isEmpty else { error = "请填写主机或 IP"; return }
        guard !v.host.contains(" ") else { error = "主机地址不能包含空格"; return }
        if !v.password.isEmpty && !v.privateKey.isEmpty {
            error = "密码和私钥只填一个即可（当前两个都填了，登录时优先用密码）"
            return
        }
        if !v.privateKey.isEmpty && !v.privateKey.contains("PRIVATE KEY") {
            error = "私钥格式不对：内容里找不到 PRIVATE KEY 标记，请整段复制（含 BEGIN / END 行）"
            return
        }
        error = ""
        onSave(v)
    }
}
