import SwiftUI
import WebKit
import AppKit

// 内嵌 OpenIDEA Web IDE：把 DeviceExecutor `ide.open` 返回的
// http://127.0.0.1:<port>/?token=… 直接在 WKWebView 里打开。
//
// 走顶层导航（不是 iframe）：OpenIDEA 的 X-Frame-Options: DENY / CSP frame-ancestors 'none'
// 只拦跨站 iframe；WKWebView 顶层加载不受影响，而且页面 Origin 就是 127.0.0.1:port，
// 它的 /api/ws 同源校验能通过、HttpOnly cookie 会正常保存。
//
// 重新加载：父视图改变 id 让 NSViewRepresentable 重建一次即可（token URL 只在启动时用一次，
// 之后靠 WKWebView 的 cookie 会话；重建时重新加载原 URL 会再走一次 token → 302 落 cookie）。

struct OpenIDEAEmbeddedView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: config)
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        // 同一个 URL 不重复 load（token 只在首次导航有效；重复 load 可能把会话冲掉）。
        if nsView.url == nil, nsView.isLoading == false {
            nsView.load(URLRequest(url: url))
        }
    }
}
