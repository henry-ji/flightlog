import Foundation
import WebKit

/* 网页 ↔ 原生桥：存储限三个 JSON 文件（App 沙盒 Application Support），
   网络代理限白名单 HTTPS 主机（GitHub / 飞常准 / Kiwi / RapidAPI），绕开 WKWebView 的 CORS 限制。 */
final class Bridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var webView: WKWebView?

    private let docs: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("FlightLog", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private let channels = ["data": "flightlog.json", "settings": "settings.json", "local": "local.json"]
    private let allowedHosts: Set<String> = [
        "api.github.com", "c-gw.variflight.com", "images.kiwi.com", "aerodatabox.p.rapidapi.com"
    ]

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        let reply: (Any?, String?) -> Void = { value, err in
            DispatchQueue.main.async { replyHandler(value, err) }
        }
        guard let body = message.body as? [String: Any], let op = body["op"] as? String else {
            reply(nil, "bad message"); return
        }
        switch op {
        case "read":
            guard let ch = body["path"] as? String, let name = channels[ch] else {
                reply(nil, "bad path"); return
            }
            let url = docs.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
                reply(["text": text], nil)
            } else {
                reply([String: String](), nil)
            }
        case "write":
            guard let ch = body["path"] as? String, let name = channels[ch],
                  let text = body["text"] as? String else {
                reply(nil, "bad write"); return
            }
            do {
                try atomicWrite(text, to: docs.appendingPathComponent(name))
                reply(["ok": true, "savedAt": ISO8601DateFormatter().string(from: Date())], nil)
            } catch {
                reply(["ok": false, "error": error.localizedDescription], nil)
            }
        case "fetch":
            guard let urlStr = body["url"] as? String, let url = URL(string: urlStr),
                  let host = url.host, allowedHosts.contains(host), url.scheme == "https" else {
                reply(nil, "host not allowed"); return
            }
            var req = URLRequest(url: url)
            req.httpMethod = (body["method"] as? String) ?? "GET"
            req.timeoutInterval = 40
            if let headers = body["headers"] as? [String: String] {
                for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            }
            if let b = body["body"] as? String { req.httpBody = b.data(using: .utf8) }
            Task {
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    let http = resp as? HTTPURLResponse
                    var headers: [String: String] = [:]
                    for (k, v) in http?.allHeaderFields ?? [:] {
                        if let ks = k as? String, let vs = v as? String { headers[ks.lowercased()] = vs }
                    }
                    reply(["status": http?.statusCode ?? 0,
                           "bodyB64": data.base64EncodedString(),
                           "headers": headers], nil)
                } catch {
                    reply(["status": 0, "bodyB64": "", "headers": [String: String](),
                           "error": error.localizedDescription], nil)
                }
            }
        default:
            reply(nil, "unknown op")
        }
    }

    private func atomicWrite(_ text: String, to url: URL) throws {
        let tmp = url.appendingPathExtension("tmp")
        try text.write(to: tmp, atomically: false, encoding: .utf8)
        let fh = try FileHandle(forWritingTo: tmp)
        try fh.synchronize()
        try fh.close()
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: url)
        }
    }
}