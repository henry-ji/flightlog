import Foundation

enum FlightSort: String, CaseIterable, Identifiable {
    case newest = "最新优先", oldest = "最早优先", duration = "最长优先", distance = "最远优先"
    var id: Self { self }
}

struct FlightQuery: Equatable {
    var search = "", year = "", airline = ""
    var sort: FlightSort = .newest

    func results(_ flights: [Flight], in catalog: Catalog) -> [Flight] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace)
        return flights.filter { f in
            guard year.isEmpty || f.year == year, airline.isEmpty || f.airline == airline else { return false }
            if words.isEmpty { return true }
            let carrier = catalog.carrier(f)
            var values = [f.num, f.date, f.airline, carrier.name, carrier.short, f.dep, f.arr,
                          f.aircraft, f.reg, f.note, L(f.cabin), f.seat]
            for code in [f.dep, f.arr] {
                if let airport = catalog.airports[code] { values += [airport.name, airport.city, airport.displayCountry] }
            }
            let text = values.joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }.sorted { a, b in
            switch sort {
            case .duration where a.durationMin != b.durationMin: return a.durationMin > b.durationMin
            case .distance where a.distanceKm != b.distanceKm: return a.distanceKm > b.distanceKm
            case .oldest: return (a.date, a.depTime, a.id) < (b.date, b.depTime, b.id)
            default: return (a.date, a.depTime, a.id) > (b.date, b.depTime, b.id)
            }
        }
    }
}

struct FlightGroup: Identifiable {
    let id: String
    let flights: [Flight]
    let km, minutes: Int
    var count: Int { flights.count }

    init(_ name: String, flights: [Flight]) {
        id = name
        self.flights = flights
        km = flights.reduce(0) { $0 + $1.distanceKm }
        minutes = flights.reduce(0) { $0 + $1.durationMin }
    }

    static func ranked(_ flights: [Flight], by key: (Flight) -> String) -> [Self] {
        Dictionary(grouping: flights, by: key).map { Self($0.key, flights: $0.value) }
            .sorted { (-$0.count, -$0.minutes, $0.id) < (-$1.count, -$1.minutes, $1.id) }
    }
}

struct Insights {
    let all: FlightGroup
    let airlines, models, makers, airports, routes, periods: [FlightGroup]
    let countryCount, domestic, international, unknown, early, onTime, actualMinutes: Int
    let delays: [Int]
    let longest, shortest, worst: Flight?
    var punctuality: Double? { delays.isEmpty ? nil : Double(onTime) / Double(delays.count) }
    var meanDelay: Int? { delays.isEmpty ? nil : Int((Double(delays.reduce(0, +)) / Double(delays.count)).rounded()) }

    init(_ flights: [Flight], in catalog: Catalog, monthly: Bool = false) {
        all = FlightGroup(L("全部"), flights: flights)
        airlines = FlightGroup.ranked(flights, by: \.airline)
        models = FlightGroup.ranked(flights) { $0.aircraft.or(L("未知机型")) }
        makers = FlightGroup.ranked(flights) { Aircraft($0.aircraft).maker }
        routes = FlightGroup.ranked(flights, by: \.route)
        periods = FlightGroup.ranked(flights) { monthly ? String($0.date.dropFirst(5).prefix(2)) : $0.year }
            .sorted { $0.id < $1.id }
        var visits: [String: [Flight]] = [:]
        var local = 0, abroad = 0
        for flight in flights {
            visits[flight.dep, default: []].append(flight)
            visits[flight.arr, default: []].append(flight)
            if let departure = catalog.airports[flight.dep]?.country, !departure.isEmpty,
               let arrival = catalog.airports[flight.arr]?.country, !arrival.isEmpty {
                if departure == arrival { local += 1 } else { abroad += 1 }
            }
        }
        airports = visits.map { FlightGroup($0.key, flights: $0.value) }.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.id < $1.id
        }
        countryCount = Set(visits.keys.compactMap { catalog.airports[$0]?.country }.filter { !$0.isEmpty }).count
        domestic = local
        international = abroad
        unknown = flights.count - local - abroad
        delays = flights.compactMap(\.arrDelayMin)
        onTime = delays.filter { $0 <= 15 }.count
        early = delays.filter { $0 < 0 }.count
        actualMinutes = flights.compactMap(\.actualDurationMin).reduce(0, +)
        let timed = flights.filter { $0.durationMin > 0 }
        longest = timed.max { $0.durationMin < $1.durationMin }
        shortest = timed.min { $0.durationMin < $1.durationMin }
        worst = flights.filter { $0.arrDelayMin != nil }.max { ($0.arrDelayMin ?? 0) < ($1.arrDelayMin ?? 0) }
    }
}

struct Aircraft {
    let maker, family, code: String

    init(_ raw: String) {
        let s = raw.compactCode
        func find(_ pattern: String) -> String {
            s.range(of: pattern, options: .regularExpression).map { String(s[$0]) } ?? ""
        }
        let variant = String(find("(?<=-)[0-9]{1,2}(?=00)"))
        let airbus = find("A3[0-9]{2}")
        let boeing = find("7[0-9]{2}")
        let neo = s.matches("NEO|NX|ACF|N$")
        if !airbus.isEmpty || s.matches("^(AIRBUS|空客|A2|A3)") {
            maker = L("空客")
            family = (["A318", "A319", "A320", "A321", "A32N", "A21N", "A20N"].contains(airbus.or(s)) ? "A320" : airbus.or(L("其他"))) + L("系列")
        } else if !boeing.isEmpty || s.matches("^(BOEING|波音|B?7)") {
            maker = L("波音")
            family = boeing.or(L("其他")) + L("系列")
        } else if s.matches("COMAC|商飞|ARJ21|C919|C909") {
            maker = L("中国商飞")
            family = s.contains("919") ? L("C919 系列") : L("C909 系列")
        } else {
            maker = L("其他")
            family = L("其他机型")
        }
        if let special = ["ARJ21":"ARJ","C909":"ARJ","A20N":"20N","A21N":"21N",
                          "32N":"20N","32Q":"21N","31N":"19N"][s] {
            code = special
        } else if s.contains("ARJ21") || s.contains("C909") { code = "ARJ" }
        else if s.matches("^[A-Z0-9]{3}$") { code = s }
        else if !airbus.isEmpty {
            switch airbus {
            case "A319": code = neo ? "19N" : "319"
            case "A320": code = neo ? "20N" : "320"
            case "A321": code = neo ? "21N" : "321"
            case "A330": code = (neo || ["8","9"].contains(variant)) ? (variant == "9" ? "339" : "338") : (["2","3"].contains(variant) ? "33" + variant : "330")
            case "A340": code = "34" + variant.or("0")
            case "A350": code = variant == "10" ? "351" : "359"
            case "A380": code = "388"
            default: code = String(airbus.dropFirst())
            }
        } else if !boeing.isEmpty {
            switch boeing {
            case "737" where s.contains("MAX"):
                let number = find("(?<=MAX)[0-9]+")
                code = number == "10" ? "7MJ" : "7M" + number.or("8")
            case "777":
                if s.contains("LR") { code = "77L" }
                else if variant == "3" && s.contains("ER") { code = "77W" }
                else { code = "77" + variant.or("2") }
            case "787": code = s.contains("-10") ? "781" : s.contains("-9") ? "789" : "788"
            case "747" where s.contains("SP"): code = "74L"
            default: code = variant.count == 1 ? String(boeing.prefix(2)) + variant : boeing
            }
        } else { code = "" }
    }
}
