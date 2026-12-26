import SwiftUI
import WebKit

// MARK: - 邮件 HTML 正文渲染（WKWebView）
//
// 职责：把邮件原始 HTML 渲染成只读阅读视图；阅读页在 htmlBody 非空时用它，否则退回纯文本。
// 位置：UI/Features/Mail 展示层，NSViewRepresentable 桥接 WKWebView，被 MailReadingPane 调用。
// 注意：加载前必须剥掉 <script>（邮件 HTML 不可信）；正文链接一律交系统浏览器打开，不在面板内导航。

struct MailHTMLView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.navigationDelegate = context.coordinator
        w.setValue(false, forKey: "drawsBackground")
        w.underPageBackgroundColor = .clear
        return w
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        // 去掉脚本，只保留排版所需的样式与结构
        let safe = html.replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: "",
                                             options: [.regularExpression, .caseInsensitive])
        guard context.coordinator.lastHTML != safe else { return }
        context.coordinator.lastHTML = safe
        let wrapped = """
        <html><head><meta charset="utf-8"><style>
        body{font-family:-apple-system,'PingFang SC','Helvetica Neue',sans-serif;font-size:13px;\
        color:#1f2937;margin:0;padding:16px;background:transparent;word-break:break-word;line-height:1.55;}
        img{max-width:100%;height:auto;}
        a{color:#0D9488;}
        table{max-width:100%;}
        pre{white-space:pre-wrap;}
        </style></head><body>\(safe)</body></html>
        """
        webView.loadHTMLString(wrapped, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator: NSObject, WKNavigationDelegate {
        var lastHTML = ""
        // 正文里的链接交给系统浏览器打开，不在阅读面板里跳转
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
