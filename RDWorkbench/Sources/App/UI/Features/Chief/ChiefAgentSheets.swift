// 总管事页挂的各个 sheet，拆出来让主对话视图不再掺展示容器代码。
//
// 分层：UI/Features/Chief 的弹层入口。当前只有「邮件 Agent」一个 sheet，
// 界面本体在 UI/Features/Mail/MailAgentsView.swift（不归总管事模块维护）。
// 维护注意：新增 sheet 把内容视图放这里，主视图只留 isPresented 与入口按钮。

import SwiftUI

/// 邮件 Agent 面板的弹层壳（内容与逻辑都在邮件中心模块）
struct ChiefMailAgentsSheet: View {
    var body: some View {
        MailAgentsView()
    }
}
