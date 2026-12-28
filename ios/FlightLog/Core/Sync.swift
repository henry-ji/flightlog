import Foundation

typealias JSONObject = [String: Any]

struct Response {
    let data: Data
    let status: Int
    var headers: [String: String] = [:]
    var success: Bool { (200..<300).contains(status) }

    func object() throws -> JSONObject {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? JSONObject else {
            throw FlightError(L("服务返回的内容格式不正确"))
        }
        return obj
    }
}

protocol Transport {
    func send(_ request: URLRequest) async throws -> Response
}

final class Network: NSObject, Transport, URLSessionTaskDelegate {
    static let shared = Network()
    private let session = URLSession(configuration: .ephemeral)

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward credentials when a provider redirects to a different host.
        completionHandler(request.url?.host == response.url?.host && request.url?.scheme == "https" ? request : nil)
    }

    func send(_ request: URLRequest) async throws -> Response {
        try Task.checkCancellation()
        let (bytes, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else { throw FlightError(L("网络响应异常")) }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields { headers[String(describing: key).lowercased()] = String(describing: value) }
        return Response(data: bytes, status: http.statusCode, headers: headers)
    }
}

struct CloudConfig: Codable, Equatable {
    var enabled = false, repo = "", owner = "", settingsTs = ""
    var token: String?
    var ready: Bool { enabled && !(token ?? "").isEmpty && !repo.isEmpty }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        repo = try c.decodeIfPresent(String.self, forKey: .repo) ?? ""
        owner = try c.decodeIfPresent(String.self, forKey: .owner) ?? ""
        settingsTs = try c.decodeIfPresent(String.self, forKey: .settingsTs) ?? ""
        token = try c.decodeIfPresent(String.self, forKey: .token)
    }

    var publicPart: Self {
        var result = self
        result.token = nil
        return result
    }
}

struct SharedSettings: Codable, Equatable {
    var vals: [String: String]
    var updatedAt: String

    init(_ preferences: [String: String], timestamp: String) {
        // Only the desktop pan preference is shared. Never include tokens or query keys.
        vals = preferences.filter { $0.key == "panDir" }
        updatedAt = timestamp
    }
}

struct CloudResult {
    let book: FlightBook
    let settings: SharedSettings
}

struct GitHub {
    private let token: String
    private let repo: String
    private let transport: Transport

    init(config: CloudConfig, transport: Transport = Network.shared) {
        token = (config.token ?? "").trimmed
        repo = config.repo.trimmed
        self.transport = transport
    }

    private enum UploadError: Error { case conflict }

    private func send(_ path: String, method: String = "GET", body: JSONObject? = nil) async throws -> Response {
        guard !token.isEmpty else { throw FlightError(L("请填写 GitHub 访问令牌")) }
        guard let url = URL(string: "https://api.github.com/" + path) else { throw FlightError(L("仓库路径无效")) }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let response = try await transport.send(request)
        if [401, 403].contains(response.status) { throw FlightError(L("请检查 GitHub 令牌和仓库读写权限")) }
        return response
    }

    private func validate(_ path: String) throws {
        guard path.matches("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$"), !path.hasSuffix("/."), !path.hasSuffix("/..") else {
            throw FlightError(L("仓库请使用 用户名/仓库名 格式"))
        }
    }

    func verify(_ path: String) async throws -> Bool {
        try validate(path)
        let response = try await send("repos/" + path)
        if response.status == 404 { return false }
        guard response.success else { throw FlightError(L("无法访问仓库（{0}）", "\(response.status)")) }
        guard try response.object()["private"] as? Bool == true else {
            throw FlightError(L("航班记录只能同步到私有仓库，请检查仓库可见性"))
        }
        return true
    }

    func connect() async throws -> (owner: String, repo: String, exists: Bool) {
        let user = try await send("user")
        guard user.success, let login = try user.object()["login"] as? String else { throw FlightError(L("无法读取 GitHub 用户信息")) }
        let path = repo.or(login + "/flightlog-data")
        return (login, path, try await verify(path))
    }

    func create(for owner: String) async throws {
        try validate(repo)
        guard repo.lowercased().hasPrefix(owner.lowercased() + "/") else {
            throw FlightError(L("请使用自己账号下的仓库名"))
        }
        let result = try await send("user/repos", method: "POST", body: [
            "name": String(repo.split(separator: "/")[1]), "private": true, "description": L("FlightLog 跨设备同步数据")
        ])
        guard result.success else { throw FlightError(L("创建失败，请确认权限和仓库名称（{0}）", "\(result.status)")) }
    }

    private func get<T: Decodable>(_ name: String, as: T.Type) async throws -> (value: T, sha: String)? {
        let path = "repos/\(repo)/contents/\(name)"
        let result = try await send(path)
        if result.status == 404 { return nil }
        guard result.success else { throw FlightError(L("读取 {0} 失败（{1}）", "\(name)", "\(result.status)")) }
        let obj = try result.object()
        guard let sha = obj["sha"] as? String else { throw FlightError(L("仓库缺少文件版本信息")) }
        let data: Data
        if obj["encoding"] as? String == "none" {
            let raw = try await send("repos/\(repo)/git/blobs/\(sha)")
            guard raw.success, let base64 = try raw.object()["content"] as? String,
                  let decoded = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
                throw FlightError(L("仓库文件过大或无法读取"))
            }
            data = decoded
        } else {
            guard let base64 = obj["content"] as? String,
                  let decoded = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
                throw FlightError(L("仓库文件无法解码"))
            }
            data = decoded
        }
        return (try JSONDecoder().decode(T.self, from: data), sha)
    }

    private func put<T: Encodable>(_ name: String, value: T, sha: String?) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var body: JSONObject = ["message": "FlightLog sync \(Clock.stamp())",
                                "content": try encoder.encode(value).base64EncodedString()]
        body["sha"] = sha
        let result = try await send("repos/\(repo)/contents/\(name)", method: "PUT", body: body)
        if [409, 422].contains(result.status) { throw UploadError.conflict }
        if !result.success { throw FlightError(L("写入 {0} 失败（{1}）", "\(name)", "\(result.status)")) }
    }

    func synchronize(_ local: FlightBook, settings: SharedSettings) async throws -> CloudResult {
        guard try await verify(repo) else { throw FlightError(L("仓库不可见，请检查权限或创建私有仓库")) }
        for _ in 0..<3 {
            try Task.checkCancellation()
            async let remoteData = get("flightlog.json", as: FlightBook.self)
            async let remotePrefs = get("settings.json", as: SharedSettings.self)
            let (data, prefs) = try await (remoteData, remotePrefs)
            let merged = data.map { local.merged(with: $0.value) } ?? local
            var next = settings
            if let remote = prefs?.value, remote.updatedAt > settings.updatedAt {
                next = SharedSettings(remote.vals, timestamp: remote.updatedAt)
            }
            if next.updatedAt.isEmpty { next.updatedAt = Clock.stamp() }
            do {
                try Task.checkCancellation()
                if data?.value != merged { try await put("flightlog.json", value: merged, sha: data?.sha) }
                if prefs?.value != next { try await put("settings.json", value: next, sha: prefs?.sha) }
                return CloudResult(book: merged, settings: next)
            } catch UploadError.conflict { continue }
        }
        throw FlightError(L("仓库仍在更新，已保留本机记录，稍后重试"))
    }
}
