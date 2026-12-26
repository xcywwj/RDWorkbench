// AppKit 原生密码输入框（NSViewRepresentable），锁屏页与设置页共用。
//
// 分层位置：UI/Components 的通用输入组件，只包一层 NSTextField，聚焦 / 回车等交互交给 AppKit。
// 维护注意：为什么不用 SwiftUI 的 SecureField——它在锁屏的视图层级（dsField 修饰 + 定高容器）里
// 会出现「点击不聚焦、没光标、打不了字」；明文 / 密文切换要靠调用方换 isSecure 并改 .id 强制重建。

import SwiftUI
import AppKit

/// AppKit 原生密码输入框（为什么不用 SwiftUI SecureField 见文件头）
struct PasswordInput: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isSecure: Bool = true
    var autofocus: Bool = false
    var onSubmit: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        // 这里的边框/背景全部关掉：外观由外面的 dsField 统一画，避免和 SwiftUI 的描边叠成双层
        let field: NSTextField = isSecure ? NSSecureTextField() : NSTextField()
        field.placeholderString = placeholder
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 14)
        field.textColor = .labelColor
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submitAction)
        if autofocus {
            // 延后一拍：makeNSView 时字段还没挂进窗口，直接 makeFirstResponder 会失败
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        // 先比较再赋值：无条件回写会把光标顶到末尾（边输边改时会跳）
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    /// 为什么要有 coordinator：NSTextField 的 delegate / target 需要一个 NSObject，
    /// SwiftUI 的 struct 不是 NSObject，只能用一个类把事件转回 Binding。
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PasswordInput
        init(_ parent: PasswordInput) { self.parent = parent }

        @objc func submitAction() { parent.onSubmit() }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        // 回车提交：返回 true 表示已处理，拦住系统的「叮」提示音
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                submitAction()
                return true
            }
            return false
        }
    }
}
