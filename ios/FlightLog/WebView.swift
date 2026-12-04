import SwiftUI
import WebKit

struct WebViewContainer: UIViewRepresentable {
    func makeCoordinator() -> Bridge { Bridge() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addScriptMessageHandler(
            context.coordinator, contentWorld: .page, name: "flightlog")
        let inject = """
        window.flightlogNative = {
          read: function (p) { return window.webkit.messageHandlers.flightlog.postMessage({ op: "read", path: p }); },
          write: function (p, t) { return window.webkit.messageHandlers.flightlog.postMessage({ op: "write", path: p, text: t }); },
          fetch: function (r) { return window.webkit.messageHandlers.flightlog.postMessage(Object.assign({ op: "fetch" }, r)); }
        };
        if (document.documentElement) { document.documentElement.classList.add("native-ios"); }
        else { window.addEventListener("DOMContentLoaded", function () { document.documentElement.classList.add("native-ios"); }); }
        """
        cfg.userContentController.addUserScript(
            WKUserScript(source: inject, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.scrollView.contentInsetAdjustmentBehavior = .never
        // 页面级捏合缩放禁用；地图捏合由 Leaflet touch 事件自行处理
        web.scrollView.pinchGestureRecognizer?.isEnabled = false
        web.backgroundColor = UIColor(red: 0.027, green: 0.047, blue: 0.094, alpha: 1)
        web.scrollView.backgroundColor = web.backgroundColor
        web.isOpaque = false
        context.coordinator.webView = web
        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}