import Foundation

struct FlightBook: Codable, Equatable {
    var flights: [Flight] = []
    var customAirports: [String: Airport] = [:]
    var customAirlines: [String: Airline] = [:]
    var airlineColors: [String: String] = [:]
    var airlineColors2: [String: String] = [:]
    var deleted: [String: String] = [:]
    var fieldTs: [String: String] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        flights = try c.decode([Flight].self, forKey: .flights)
        customAirports = try c.decodeIfPresent([String: Airport].self, forKey: .customAirports) ?? [:]
        customAirlines = try c.decodeIfPresent([String: Airline].self, forKey: .customAirlines) ?? [:]
        airlineColors = try c.decodeIfPresent([String: String].self, forKey: .airlineColors) ?? [:]
        airlineColors2 = try c.decodeIfPresent([String: String].self, forKey: .airlineColors2) ?? [:]
        deleted = try c.decodeIfPresent([String: String].self, forKey: .deleted) ?? [:]
        fieldTs = try c.decodeIfPresent([String: String].self, forKey: .fieldTs) ?? [:]
        try validate()
    }

    func validate() throws {
        var keys = Set<String>()
        for f in flights {
            guard !f.num.trimmed.isEmpty, !f.dep.isEmpty, !f.arr.isEmpty,
                  f.date.matches("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"), Clock.date(f.date, in: .gmt) != nil,
                  (0...100000).contains(f.distanceKm), (0...10080).contains(f.durationMin),
                  [f.arrDelayMin, f.depDelayMin, f.actualDurationMin].compactMap({ $0 }).allSatisfy({ (-10080...10080).contains($0) })
            else { throw FlightError(L("航段 {0} 缺少有效的日期、机场或飞行数据", "\(f.num)")) }
            guard keys.insert(f.id).inserted else { throw FlightError(L("文件含重复的航段 ID，请检查 {0}", "\(f.num)")) }
        }
        for (code, airport) in customAirports {
            guard code == airport.code else { throw FlightError(L("机场代码不匹配 {0}", "\(code)")) }
            try airport.validate()
        }
    }

    func catalog(base: Catalog) -> Catalog {
        var result = base
        result.airports.merge(customAirports) { _, new in new }
        result.airlines.merge(customAirlines) { _, new in new }
        for flight in flights where result.airlines[flight.airline] == nil {
            result.airlines[flight.airline] = result.carrier(flight)
        }
        for (code, color) in airlineColors { result.airlines[code]?.color = color }
        for (code, color) in airlineColors2 { result.airlines[code]?.color2 = color }
        return result
    }

    mutating func recalculate(using base: Catalog) {
        let index = catalog(base: base)
        for i in flights.indices { flights[i].calculate(in: index) }
    }

    mutating func put(_ flight: Flight, at time: String = Clock.stamp()) {
        var item = flight
        item.updatedAt = time
        deleted.removeValue(forKey: item.id)
        if let index = flights.firstIndex(where: { $0.id == item.id }) { flights[index] = item }
        else { flights.append(item) }
    }

    mutating func remove(_ id: String, at time: String = Clock.stamp()) {
        flights.removeAll { $0.id == id }
        deleted[id] = time
    }

    mutating func stampChanges(from old: FlightBook, at time: String = Clock.stamp()) {
        if customAirports != old.customAirports { fieldTs["customAirports"] = time }
        if customAirlines != old.customAirlines { fieldTs["customAirlines"] = time }
        if airlineColors != old.airlineColors { fieldTs["airlineColors"] = time }
        if airlineColors2 != old.airlineColors2 { fieldTs["airlineColors2"] = time }
    }

    // Replacement imports also mark removed flights so another device cannot resurrect them.
    func replacing(with incoming: FlightBook, at time: String = Clock.stamp()) -> FlightBook {
        var next = incoming
        let active = Set(incoming.flights.map(\.id))
        next.deleted.merge(deleted, uniquingKeysWith: max)
        for flight in flights where !active.contains(flight.id) { next.deleted[flight.id] = time }
        for i in next.flights.indices {
            next.flights[i].updatedAt = time
            next.deleted.removeValue(forKey: next.flights[i].id)
        }
        next.stampChanges(from: self, at: time)
        return next
    }

    // Match the desktop sync protocol. A timestamp tie must not replace populated catalogs with empty ones.
    func merged(with remote: FlightBook, now: Date = Date()) -> FlightBook {
        var result = self
        result.deleted.merge(remote.deleted, uniquingKeysWith: max)
        let cutoff = Clock.stamp(now.addingTimeInterval(-180 * 86400))
        result.deleted = result.deleted.filter { $0.value >= cutoff }
        var byID: [String: Flight] = [:]
        for item in remote.flights + flights where item.updatedAt >= (byID[item.id]?.updatedAt ?? "") {
            byID[item.id] = item
        }
        result.flights = byID.values.filter { (result.deleted[$0.id] ?? "") <= $0.updatedAt }
            .sorted { ($0.date, $0.num, $0.id) < ($1.date, $1.num, $1.id) }
        func mergeField<T>(_ key: String, _ path: WritableKeyPath<FlightBook, [String: T]>) {
            let localTime = fieldTs[key] ?? "", remoteTime = remote.fieldTs[key] ?? ""
            if remoteTime > localTime || (remoteTime == localTime && self[keyPath: path].isEmpty) {
                result[keyPath: path] = remote[keyPath: path]
            }
            result.fieldTs[key] = max(localTime, remoteTime)
        }
        mergeField("customAirports", \.customAirports)
        mergeField("customAirlines", \.customAirlines)
        mergeField("airlineColors", \.airlineColors)
        mergeField("airlineColors2", \.airlineColors2)
        return result
    }

    func exported() throws -> Data {
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? [String: Any] ?? [:]
        obj["app"] = "FlightLog"
        obj["version"] = 1
        obj["exportedAt"] = Clock.stamp()
        return try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    }

    func importing(_ data: Data) throws -> FlightBook {
        guard data.count <= 32 * 1024 * 1024 else { throw FlightError(L("文件超过 32 MB")) }
        let raw = try JSONSerialization.jsonObject(with: data)
        var next: FlightBook
        if raw is [Any] {
            next = self
            next.flights = try JSONDecoder().decode([Flight].self, from: data)
        } else {
            next = try JSONDecoder().decode(FlightBook.self, from: data)
            if let obj = raw as? [String: Any] {
                if obj["customAirports"] == nil { next.customAirports = customAirports }
                if obj["customAirlines"] == nil { next.customAirlines = customAirlines }
                if obj["airlineColors"] == nil { next.airlineColors = airlineColors }
                if obj["airlineColors2"] == nil { next.airlineColors2 = airlineColors2 }
            }
        }
        guard !next.flights.isEmpty else { throw FlightError(L("备份中没有航段")) }
        try next.validate()
        return next
    }
}

struct FlightDisk {
    let folder: URL
    private var backups: URL { folder.appendingPathComponent("backups", isDirectory: true) }
    private let fm = FileManager.default
    static let standard = FlightDisk(folder: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("FlightLog", isDirectory: true))

    func read<T: Decodable>(_ filename: String, default fallback: T) throws -> T {
        let file = folder.appendingPathComponent(filename)
        let bytes: Data
        do { bytes = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return fallback }
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    func write<T: Encodable>(_ value: T, to filename: String) throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        let bytes = try encoder.encode(value)
        let url = folder.appendingPathComponent(filename)
        if filename == "flightlog.json", fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: backups, withIntermediateDirectories: true)
            let name = Clock.stamp().replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString + ".json"
            try fm.copyItem(at: url, to: backups.appendingPathComponent(name))
        }
        #if os(iOS)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: url, options: .atomic)
        #endif
        if filename == "flightlog.json" {
            for old in snapshots().dropFirst(40) { try? fm.removeItem(at: old) }
        }
    }

    func snapshots() -> [URL] {
        let files = (try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
