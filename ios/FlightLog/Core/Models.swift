import Foundation

/// Localize only interface strings. Insert values in a single pass so braces in user data stay literal.
func L(_ key: String, _ arguments: String...) -> String {
    let fallback = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    let template = arguments.first == "1"
        ? Bundle.main.localizedString(forKey: key + ".one", value: fallback, table: nil)
        : fallback
    guard !arguments.isEmpty else { return template }
    var output = ""
    var rest = template[...]
    while let start = rest.firstIndex(of: "{"), let end = rest[start...].firstIndex(of: "}"),
          let index = Int(rest[rest.index(after: start)..<end]), arguments.indices.contains(index) {
        output += rest[..<start] + arguments[index]
        rest = rest[rest.index(after: end)...]
    }
    return output + rest
}


struct FlightError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var compactCode: String { uppercased().filter { !$0.isWhitespace } }
    func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
    func or(_ fallback: String) -> String { isEmpty ? fallback : self }
}

enum Clock {
    static func stamp(_ date: Date = Date()) -> String {
        date.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    static func day(_ date: Date = Date()) -> String {
        let pieces = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", pieces.year!, pieces.month!, pieces.day!)
    }

    static func date(_ day: String, _ time: String = "12:00", in zone: TimeZone = .current) -> Date? {
        let d = day.split(separator: "-").compactMap { Int($0) }
        let t = time.split(separator: ":").compactMap { Int($0) }
        guard d.count == 3, t.count == 2, (1...9999).contains(d[0]), (1...12).contains(d[1]),
              (1...31).contains(d[2]), (0..<24).contains(t[0]), (0..<60).contains(t[1]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = DateComponents(year: d[0], month: d[1], day: d[2], hour: t[0], minute: t[1])
        guard let result = calendar.date(from: parts), calendar.date(result, matchesComponents: parts) else { return nil }
        return result
    }

    static func time(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    static func duration(_ minutes: Int) -> String {
        guard minutes > 0 else { return "—" }
        let hours = minutes / 60, rest = minutes % 60
        return (hours > 0 ? L("{0}小时", "\(hours)") : "") + (rest > 0 ? L("{0}分", "\(rest)") : "")
    }

    static func delay(_ minutes: Int) -> String {
        if minutes == 0 { return L("准点") }
        return (minutes > 0 ? L("晚 ") : L("早 ")) + duration(abs(minutes))
    }
}

// Desktop records use IANA names for catalog airports and numeric UTC hours for custom entries.
enum AirportZone: Codable, Equatable {
    case name(String), hours(Double)

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let offset = try? value.decode(Double.self) {
            guard (-18...18).contains(offset) else { throw FlightError(L("机场时差超出范围")) }
            self = .hours(offset)
        } else {
            let id = try value.decode(String.self)
            if let offset = Double(id), (-18...18).contains(offset) { self = .hours(offset) }
            else if TimeZone(identifier: id) != nil { self = .name(id) }
            else { throw FlightError(L("无法识别时区 {0}", "\(id)")) }
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .hours(let hours): try value.encode(hours)
        case .name(let id): try value.encode(id)
        }
    }

    var timeZone: TimeZone {
        switch self {
        case .name(let id): return TimeZone(identifier: id) ?? .gmt
        case .hours(let hours): return TimeZone(secondsFromGMT: Int((hours * 3600).rounded())) ?? .gmt
        }
    }

    func label(on date: Date) -> String {
        let minutes = timeZone.secondsFromGMT(for: date) / 60
        let remainder = abs(minutes) % 60
        return "UTC" + (minutes < 0 ? "−" : "+") + String(abs(minutes) / 60)
            + (remainder == 0 ? "" : String(format: ":%02d", remainder))
    }
}

struct Airport: Codable, Equatable, Identifiable {
    var code, name, city, country: String
    var lat, lon: Double
    var tz: AirportZone
    var custom: Bool?
    var id: String { code }
    var displayCountry: String { custom == true ? country : L(country) }
    var place: String { city.or(name) }

    func validate() throws {
        guard !name.trimmed.isEmpty, code.matches("^[A-Z0-9]{2,4}$"),
              (-90...90).contains(lat), (-180...180).contains(lon) else {
            throw FlightError(L("请检查机场 {0} 的名称、代码和经纬度", "\(code)"))
        }
    }

    func distance(to other: Airport) -> Int {
        let rad = Double.pi / 180
        let a = pow(sin((other.lat - lat) * rad / 2), 2)
            + cos(lat * rad) * cos(other.lat * rad) * pow(sin((other.lon - lon) * rad / 2), 2)
        return Int((12742 * asin(sqrt(max(0, min(a, 1))))).rounded())
    }
}

struct Airline: Codable, Equatable {
    var name, short, color: String
    var color2: String?
    var logo: String?
    var custom: Bool?

    static func fallback(_ code: String, name: String) -> Airline {
        let palette = ["#38e1ff","#ff5d6c","#3ddc97","#ffb454","#ff6fb5","#8b9dff","#5eead4","#fbbf24"]
        let hash = (code + name).utf16.reduce(UInt32(0)) { $0 &* 31 &+ UInt32($1) }
        let label = name.or(code).or(L("未知航司"))
        return Airline(name: label, short: label, color: palette[Int(hash) % palette.count])
    }
}

struct Catalog: Codable, Equatable {
    var airports: [String: Airport] = [:]
    var airlines: [String: Airline] = [:]

    func carrier(_ code: String, _ name: String = "") -> Airline {
        airlines[code] ?? .fallback(code, name: name)
    }

    func carrier(_ flight: Flight) -> Airline { carrier(flight.airline, flight.airlineName) }

    func matchingAirports(_ query: String) -> [Airport] {
        let q = query.trimmed.uppercased()
        return airports.values.filter {
            q.isEmpty || [$0.code, $0.name, $0.city, $0.country, $0.displayCountry].contains { $0.uppercased().contains(q) }
        }.sorted {
            let a = $0.code.hasPrefix(q), b = $1.code.hasPrefix(q)
            return a != b ? a : $0.code < $1.code
        }
    }
}

struct Flight: Identifiable, Equatable, Codable {
    var id = UUID().uuidString
    var num = "", date = Clock.day(), airline = "", airlineName = ""
    var aircraft = "", reg = "", dep = "", arr = ""
    var depTime = "", arrTime = "", depTimeAct = "", arrTimeAct = ""
    var cabin = "经济舱", seat = "", note = ""
    var durationMin = 0, distanceKm = 0
    var depDelayMin: Int?, arrDelayMin: Int?, actualDurationMin: Int?
    var updatedAt = ""
    var depTerminal: String?, arrTerminal: String?
    var operatingAirline: String?, stopover: String?, bookingClass: String?, price: Double?

    var year: String { String(date.prefix(4)) }
    var route: String { [dep, arr].sorted().joined(separator: "–") }
    var isEmpty: Bool { num.isEmpty && dep.isEmpty && arr.isEmpty }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func string(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        id = try string(.id).or(UUID().uuidString)
        num = try string(.num)
        date = try string(.date)
        airline = try string(.airline).or(String(num.prefix(2)))
        airlineName = try string(.airlineName)
        aircraft = try string(.aircraft)
        reg = try string(.reg)
        dep = try string(.dep)
        arr = try string(.arr)
        depTime = try string(.depTime)
        arrTime = try string(.arrTime)
        depTimeAct = try string(.depTimeAct)
        arrTimeAct = try string(.arrTimeAct)
        cabin = try string(.cabin).or("经济舱")
        seat = try string(.seat)
        note = try string(.note)
        updatedAt = try string(.updatedAt)
        durationMin = try c.decodeIfPresent(Int.self, forKey: .durationMin) ?? 0
        distanceKm = try c.decodeIfPresent(Int.self, forKey: .distanceKm) ?? 0
        depDelayMin = try c.decodeIfPresent(Int.self, forKey: .depDelayMin)
        arrDelayMin = try c.decodeIfPresent(Int.self, forKey: .arrDelayMin)
        actualDurationMin = try c.decodeIfPresent(Int.self, forKey: .actualDurationMin)
        depTerminal = try c.decodeIfPresent(String.self, forKey: .depTerminal)
        arrTerminal = try c.decodeIfPresent(String.self, forKey: .arrTerminal)
        operatingAirline = try c.decodeIfPresent(String.self, forKey: .operatingAirline)
        stopover = try c.decodeIfPresent(String.self, forKey: .stopover)
        bookingClass = try c.decodeIfPresent(String.self, forKey: .bookingClass)
        if let raw = try? c.decode(String.self, forKey: .price) { price = Double(raw) }
        else { price = try c.decodeIfPresent(Double.self, forKey: .price) }
    }

    func validate(in catalog: Catalog) throws {
        guard !num.trimmed.isEmpty, airline.matches("^[A-Z0-9]{2}$") else {
            throw FlightError(L("请填写航班号并选择航空公司"))
        }
        guard dep != arr, let start = catalog.airports[dep], let end = catalog.airports[arr] else {
            throw FlightError(L("请选择两个不同的机场，或先收录缺少的机场"))
        }
        guard Clock.date(date, depTime, in: start.tz.timeZone) != nil,
              Clock.date(date, arrTime, in: end.tz.timeZone) != nil else {
            throw FlightError(L("请检查日期和计划起降时间"))
        }
    }

    // Time-of-day entries do not contain a separate arrival date. Match each actual clock
    // to its nearest scheduled day, including late goes past midnight and date-line crossings.
    func timetable(in catalog: Catalog) -> (departure: Date?, arrival: Date?, offset: Int) {
        guard let a = catalog.airports[dep], let b = catalog.airports[arr] else { return (nil, nil, 0) }
        let start = Clock.date(date, depTime, in: a.tz.timeZone)
        let end = Clock.date(date, arrTime, in: b.tz.timeZone)
        guard let start, let end else { return (start, end, 0) }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = b.tz.timeZone
        for day in -1...2 {
            if let candidate = local.date(byAdding: .day, value: day, to: end), candidate > start {
                return (start, candidate, day)
            }
        }
        return (start, end, 0)
    }

    mutating func calculate(in catalog: Catalog) {
        guard let a = catalog.airports[dep], let b = catalog.airports[arr] else { return }
        distanceKm = a.distance(to: b)
        let plan = timetable(in: catalog)
        func minutes(_ from: Date?, _ to: Date?) -> Int? {
            guard let from, let to else { return nil }
            return Int((to.timeIntervalSince(from) / 60).rounded())
        }
        func actual(_ time: String, _ airport: Airport, _ scheduled: Date?) -> Date? {
            guard let sameDay = Clock.date(date, time, in: airport.tz.timeZone) else { return nil }
            guard let scheduled else { return sameDay }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = airport.tz.timeZone
            return (-2...3).compactMap { calendar.date(byAdding: .day, value: $0, to: sameDay) }
                .min { abs($0.timeIntervalSince(scheduled)) < abs($1.timeIntervalSince(scheduled)) }
        }
        durationMin = minutes(plan.departure, plan.arrival) ?? 0
        let takeoff = actual(depTimeAct, a, plan.departure)
        let landing = actual(arrTimeAct, b, plan.arrival)
        depDelayMin = minutes(plan.departure, takeoff)
        arrDelayMin = minutes(plan.arrival, landing)
        actualDurationMin = minutes(takeoff, landing).map { $0 > 0 ? $0 : ($0 % 1440) + 1440 }
    }
}
