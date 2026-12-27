import XCTest
@testable import FlightCore

private actor Mock: Transport {
    private(set) var calls: [URLRequest] = []
    let handle: (URLRequest, Int) throws -> Response
    init(_ handle: @escaping (URLRequest, Int) throws -> Response) { self.handle = handle }
    func send(_ request: URLRequest) async throws -> Response {
        calls.append(request)
        return try handle(request, calls.count)
    }
}

private func reply(_ text: String, status: Int = 200) -> Response { Response(data: Data(text.utf8), status: status) }

final class ServiceTests: XCTestCase {
    func testQuotaFallbackAndCache() async throws {
        let mock = Mock { request, n in
            if n == 1 {
                XCTAssertEqual(request.url?.host, "c-gw.variflight.com")
                return reply("", status: 402)
            }
            XCTAssertEqual(request.url?.host, "aerodatabox.p.rapidapi.com")
            return reply(#"[{"number":"CA 112","departure":{"airport":{"iata":"PEK"},"scheduledTime":{"local":"2025-01-01 09:30+08:00"}},"arrival":{"airport":{"iata":"SHA"}}}]"#)
        }
        let lookup = FlightLookup(transport: mock, usage: UserDefaults(suiteName: UUID().uuidString)!)
        let day = Clock.day()
        let result = try await lookup.flight("ca112", date: day, vf: "mock", adbKey: "mock")
        XCTAssertEqual(result.flight.depTime, "09:30")
        XCTAssertEqual(result.flight.num, "CA112")
        XCTAssertTrue(result.source.contains("回退"))
        let second = try await lookup.flight("CA 112", date: day, vf: "mock", adbKey: "mock")
        XCTAssertTrue(second.cached)
        let calls = await mock.calls
        XCTAssertEqual(calls.count, 2)
    }

    func testSessionAndServerSentEvents() async throws {
        let mock = Mock { req, n in
            switch n {
            case 1: return reply("session required", status: 400)
            case 2: return Response(data: Data("{}".utf8), status: 200, headers: ["mcp-session-id":"session1"])
            case 3: return reply("", status: 202)
            default:
                XCTAssertEqual(req.value(forHTTPHeaderField: "Mcp-Session-Id"), "session1")
                return reply(#"data: {"result":{"structuredContent":{"items":[{"FlightDepcode":"PVG","FlightArrcode":"PEK","FlightDeptimePlanDate":"9:02"}]}}}"#)
            }
        }
        let lookup = FlightLookup(transport: mock, usage: UserDefaults(suiteName: UUID().uuidString)!)
        let result = try await lookup.flight("CA981", date: "2013-10-01", vf: "mock", adbKey: "")
        XCTAssertEqual(result.flight.depTime, "09:02")
        XCTAssertEqual(result.flight.dep, "PVG")
    }

    func testNoUnintendedFallback() async throws {
        let mock = Mock { _, _ in reply("", status: 401) }
        let lookup = FlightLookup(transport: mock)
        do {
            _ = try await lookup.flight("CA981", date: Clock.day(), vf: "mock", adbKey: "mock")
            XCTFail("Invalid credentials must not trigger a different provider")
        } catch {}
        let calls = await mock.calls
        XCTAssertEqual(calls.count, 1)
    }

    func testPrivateRepositoryOnly() async throws {
        var config = CloudConfig()
        config.repo = "sample/demo"
        config.token = "mock"
        let mock = Mock { _, _ in reply(#"{"private":false}"#) }
        do {
            _ = try await GitHub(config: config, transport: mock).synchronize(FlightBook(), settings: SharedSettings([:], timestamp: ""))
            XCTFail("Should block public destinations")
        } catch { XCTAssertTrue(error.localizedDescription.contains("私有")) }
        let calls = await mock.calls
        XCTAssertEqual(calls.count, 1)
    }

    func testRetryAndNoSecrets() async throws {
        var config = CloudConfig()
        config.repo = "sample/demo"
        config.token = "private-token"
        let mock = Mock { req, n in
            if n == 1 { return reply(#"{"private":true}"#) }
            if req.httpMethod == "GET" { return reply("", status: 404) }
            let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! JSONObject
            let plain = String(decoding: Data(base64Encoded: body["content"] as! String)!, as: UTF8.self)
            XCTAssertFalse(plain.contains("private-"))
            return reply("{}", status: n == 4 ? 409 : 201)
        }
        let prefs = SharedSettings(["apiKey":"private-a", "vfKey":"private-b","token":"private-c","panDir":"follow"], timestamp: "")
        let result = try await GitHub(config: config, transport: mock).synchronize(FlightBook(), settings: prefs)
        XCTAssertEqual(result.settings.vals, ["panDir":"follow"])
        let calls = await mock.calls
        XCTAssertEqual(calls.count, 8)
    }
}
