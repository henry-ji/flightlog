import Foundation

struct LookupResult {
    var flight: Flight
    var originName: String, destinationName: String, status: String, source: String
    var cached = false
}

private extension Dictionary where Key == String, Value == Any {
    func text(_ key: String) -> String { self[key] as? String ?? (self[key] as? NSNumber)?.stringValue ?? "" }
    func object(_ key: String) -> JSONObject { self[key] as? JSONObject ?? [:] }
}

actor FlightLookup {
    enum Provider: String {
        case vf = "飞常准", adb = "AeroDataBox"
    }

    enum Failure: LocalizedError {
        case quota, session
        var errorDescription: String? {
            switch self {
            case .quota: return L("飞常准额度不足或密钥已停用，请检查账户。")
            case .session: return L("飞常准会话无效，请重试。")
            }
        }
    }

    let transport: Transport
    private var cache: [String: (Date, LookupResult)] = [:]
    private var airports: [String: Airport] = [:]
    private let usage: UserDefaults
    private let adbHost = "aerodatabox.p.rapidapi.com"
    private var month: String { String(Clock.day().prefix(7)) }

    init(transport: Transport = Network.shared, usage: UserDefaults = .standard) {
        self.transport = transport
        self.usage = usage
    }

    func counts() -> (vf: Int, adb: Int, remaining: String?) {
        (usage.integer(forKey: "vf.\(month)"), usage.integer(forKey: "adb.\(month)"),
         usage.string(forKey: "remaining.\(month)"))
    }

    private func count(_ provider: String) {
        let key = "\(provider).\(month)"
        usage.set(usage.integer(forKey: key) + 1, forKey: key)
    }

    private func adb(_ path: String, key: String) async throws -> Any {
        guard let url = URL(string: "https://\(adbHost)/\(path)") else { throw FlightError(L("请检查航班号")) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(key, forHTTPHeaderField: "x-rapidapi-key")
        request.setValue(adbHost, forHTTPHeaderField: "x-rapidapi-host")
        let response = try await transport.send(request)
        count("adb")
        if let value = response.headers["x-ratelimit-requests-remaining"] ?? response.headers["x-ratelimit-units-remaining"] {
            usage.set(value, forKey: "remaining.\(month)")
        }
        switch response.status {
        case 401, 403: throw FlightError(L("请检查 RapidAPI 密钥及 AeroDataBox 订阅"))
        case 429: throw FlightError(L("AeroDataBox 额度不足，请手动录入"))
        case 204, 404: throw FlightError(L("没有匹配的航班，请核对日期和航班号"))
        case 200...299: return try JSONSerialization.jsonObject(with: response.data)
        default: throw FlightError(L("AeroDataBox 查询失败（{0}）", "\(response.status)"))
        }
    }

    private func rpc(_ body: JSONObject, key: String, session: String? = nil) async throws -> (JSONObject, String?) {
        let url = URL(string: "https://c-gw.variflight.com/chat_message/mcp/api")!
        var request = URLRequest(url: url, timeoutInterval: 40)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let response = try await transport.send(request)
        let text = String(decoding: response.data, as: UTF8.self)
        if [400,404,406].contains(response.status), text.localizedCaseInsensitiveContains("session") { throw Failure.session }
        if [402,403].contains(response.status) { throw Failure.quota }
        if response.status == 401 { throw FlightError(L("飞常准密钥无效")) }
        guard response.success else { throw FlightError(L("飞常准请求失败（{0}）", "\(response.status)")) }
        var message: JSONObject = [:]
        if text.contains("data:") && !text.trimmed.hasPrefix("{") {
            for line in text.components(separatedBy: .newlines) where line.hasPrefix("data:") {
                if let obj = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? JSONObject,
                   obj["result"] != nil || obj["error"] != nil { message = obj }
            }
        } else if !text.trimmed.isEmpty { message = try response.object() }
        let result = message.object("result")
        let content = (result["content"] as? [JSONObject])?.first { $0.text("type") == "text" }?.text("text") ?? ""
        if message["error"] != nil || result["isError"] as? Bool == true || content.hasPrefix("Error executing tool") {
            let reason = message.object("error").text("message").or(content).lowercased()
            if reason.contains("session") { throw Failure.session }
            if reason.matches("余额|额度|积分|欠费|不足|balance|credit|quota|insufficient|payment") { throw Failure.quota }
            throw FlightError(L("飞常准未能完成查询，请核对密钥、日期和输入内容"))
        }
        return (result, response.headers["mcp-session-id"])
    }

    private func call(_ tool: String?, args: [String: String] = [:], key: String) async throws -> Any {
        var payload: JSONObject = ["jsonrpc": "2.0", "id": 2, "method": tool == nil ? "tools/list" : "tools/call"]
        if let tool { payload["params"] = ["name": tool, "arguments": args] as JSONObject }
        let result: JSONObject
        do {
            result = try await rpc(payload, key: key).0
        } catch Failure.session {
            let params: JSONObject = ["protocolVersion": "2025-03-26", "capabilities": JSONObject(),
                                      "clientInfo": ["name": "flightlog", "version": "1.0"]]
            let sid = try await rpc(["jsonrpc":"2.0", "id":1, "method":"initialize", "params":params], key: key).1
            _ = try? await rpc(["jsonrpc":"2.0", "method":"notifications/initialized"], key: key, session: sid)
            result = try await rpc(payload, key: key, session: sid).0
        }
        guard !result.isEmpty else { throw FlightError(L("飞常准没有返回内容")) }
        if tool == nil { return result }
        count("vf")
        if let structured = result["structuredContent"], !(structured is NSNull) { return structured }
        let text = (result["content"] as? [JSONObject])?.first { $0.text("type") == "text" }?.text("text") ?? ""
        return try JSONSerialization.jsonObject(with: Data(text.utf8))
    }

    func probe(_ provider: Provider, key: String) async throws {
        guard !key.trimmed.isEmpty else { throw FlightError(L("请填写密钥")) }
        switch provider {
        case .vf: _ = try await call(nil, key: key)
        case .adb: _ = try await adb("airports/iata/PEK", key: key)
        }
    }

    func airport(_ code: String, key: String) async throws -> Airport {
        if let existing = airports[code] { return existing }
        guard !key.isEmpty, code.matches("^[A-Z]{3}$") else { throw FlightError(L("需要机场三字码和飞常准密钥")) }
        let payload = try await call("getAirportInfoByCode", args: ["code":code], key: key) as? JSONObject
        let info = payload?.object("item").object("baseInfo") ?? [:]
        guard let lat = Double(info.text("lat")), let lon = Double(info.text("lon")) else {
            throw FlightError(L("未查到该机场坐标，请手动填写"))
        }
        let offset = (Double(info.text("offsetTime")) ?? 0) / 3600
        guard (-18...18).contains(offset) else { throw FlightError(L("机场时差超出范围")) }
        let value = Airport(code: code, name: info.text("cname").or(info.text("name")).or(code),
                            city: info.text("city"), country: info.text("country"), lat: lat, lon: lon,
                            tz: .hours(offset), custom: true)
        try value.validate()
        airports[code] = value
        return value
    }

    func flight(_ number: String, date: String, vf: String, adbKey: String, now: Date = Date()) async throws -> LookupResult {
        let num = number.compactCode
        guard num.matches("^[A-Z0-9]{2,3}[0-9]{1,5}[A-Z]?$"), let day = Clock.date(date) else {
            throw FlightError(L("请填写日期和正确的航班号，例如 CA981"))
        }
        let id = num + date
        if let (time, value) = cache[id], now.timeIntervalSince(time) < 600 {
            var cached = value
            cached.cached = true
            return cached
        }
        let old = now.timeIntervalSince(day) > 365 * 86400
        var found: LookupResult?
        if !vf.isEmpty {
            do {
                let data = try await call("getFlightStatus", args: ["fnum": num, "date": date], key: vf)
                let obj = data as? JSONObject
                let list = (obj?["items"] as? [JSONObject]) ?? (obj?["data"] as? [JSONObject]) ?? (data as? [JSONObject])
                guard let item = list?.first else { throw FlightError(L("未查到该航班，请核对日期和航班号")) }
                found = Self.parse(item, provider: .vf, num: num, date: date)
            } catch Failure.quota {
                guard !old, !adbKey.isEmpty else { throw Failure.quota }
            }
        }
        if found == nil {
            guard !old else { throw FlightError(L("超过一年的历史记录需要飞常准密钥，也可以手动填写")) }
            guard !adbKey.isEmpty else { throw FlightError(L("请在设置中配置查询密钥，或手动填写航班")) }
            let data = try await adb("flights/number/\(num)/\(date)", key: adbKey)
            guard let item = (data as? [JSONObject])?.first ?? (data as? JSONObject) else {
                throw FlightError(L("没有匹配的航班"))
            }
            found = Self.parse(item, provider: .adb, num: num, date: date)
            if !vf.isEmpty { found?.source += L(" · 自动回退") }
        }
        guard let found, !found.flight.dep.isEmpty, !found.flight.arr.isEmpty else {
            throw FlightError(L("未取得完整起降机场，请手动录入"))
        }
        if cache.count >= 60, let oldest = cache.min(by: { $0.value.0 < $1.value.0 })?.key { cache.removeValue(forKey: oldest) }
        cache[id] = (now, found)
        return found
    }

    private static func parse(_ obj: JSONObject, provider: Provider, num: String, date: String) -> LookupResult {
        func time(_ s: String) -> String {
            guard let range = s.range(of: #"[0-9]{1,2}:[0-9]{2}"#, options: .regularExpression) else { return "" }
            let value = String(s[range])
            return value.count == 4 ? "0" + value : value
        }
        let vf = provider == .vf
        let dep = obj.object("departure"), arr = obj.object("arrival")
        let company = obj.object("airline"), plane = obj.object("aircraft")
        var f = Flight()
        f.date = date
        f.num = obj.text(vf ? "FlightNo" : "number").or(num).compactCode
        f.airline = (vf ? obj.text("airlinesCode") : company.text("iata")).or(String(f.num.prefix(2))).compactCode
        f.airlineName = vf ? obj.text("FlightCompany") : company.text("name")
        f.dep = (vf ? obj.text("FlightDepcode") : dep.object("airport").text("iata")).compactCode
        f.arr = (vf ? obj.text("FlightArrcode") : arr.object("airport").text("iata")).compactCode
        f.depTime = time(vf ? obj.text("FlightDeptimePlanDate") : dep.object("scheduledTime").text("local"))
        f.arrTime = time(vf ? obj.text("FlightArrtimePlanDate") : arr.object("scheduledTime").text("local"))
        f.depTimeAct = time(vf ? obj.text("FlightDeptimeDate") : dep.object("actualTime").text("local"))
        f.arrTimeAct = time(vf ? obj.text("FlightArrtimeDate") : arr.object("actualTime").text("local"))
        f.depTerminal = vf ? obj.text("FlightDepTerminal") : dep.text("terminal")
        f.arrTerminal = vf ? obj.text("FlightArrTerminal") : arr.text("terminal")
        f.aircraft = vf ? obj.text("miniAirplaneModels").or(obj.text("generic")) : plane.text("model")
        f.reg = vf ? obj.text("aircraftNumber") : plane.text("reg")
        let statuses = ["Scheduled":L("计划"),"Expected":L("预计"),"CheckIn":L("值机中"),"Boarding":L("登机中"),"Departed":L("已起飞"),
                        "Active":L("飞行中"),"EnRoute":L("飞行中"),"Landed":L("已落地"),"Arrived":L("已到达"),"Cancelled":L("已取消"),
                        "Diverted":L("备降"),"Delayed":L("延误"),"GateClosed":L("舱门关闭"),"Approaching":L("进近中"),"Taxiing":L("滑行中")]
        return LookupResult(flight: f, originName: vf ? obj.text("FlightDepAirport") : dep.object("airport").text("name"),
                            destinationName: vf ? obj.text("FlightArrAirport") : arr.object("airport").text("name"),
                            status: vf ? L(obj.text("FlightState")) : statuses[obj.text("status")] ?? obj.text("status"), source: L(provider.rawValue))
    }

    func logo(_ code: String) async throws -> String {
        guard code.matches("^[A-Z0-9]{2}$"),
              let url = URL(string: "https://images.kiwi.com/airlines/64x64/\(code).png") else { throw FlightError(L("请检查航司代码")) }
        let r = try await transport.send(URLRequest(url: url, timeoutInterval: 10))
        guard r.success, r.data.count < 250_000, r.data.starts(with: [137,80,78,71,13,10,26,10]) else {
            throw FlightError(L("未找到标志，将使用航司代码"))
        }
        return "data:image/png;base64," + r.data.base64EncodedString()
    }
}
