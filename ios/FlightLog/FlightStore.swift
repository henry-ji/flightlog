import Foundation
import Security
import SwiftUI

// Only explicitly saved credentials enter this device's keychain. Legacy JSON remains
// readable on upgrade, and is stripped of old plaintext keys after a successful save.
enum Vault {
    static func access(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "FlightLog") + ".credentials",
         kSecAttrAccount as String: account]
    }

    static func read(_ account: String) throws -> String {
        var request = access(account)
        request[kSecReturnData as String] = true
        var raw: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &raw)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let bytes = raw as? Data else { throw FlightError(L("无法读取钥匙串，请解锁设备后重试")) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func save(_ value: String, for account: String) throws {
        var request = access(account)
        let data = Data(value.utf8)
        let changes: [String: Any] = [kSecValueData as String: data,
                                      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(request as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            request.merge(changes) { _, new in new }
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw FlightError(L("密钥未保存，请检查钥匙串访问权限（{0}）", "\(status)")) }
    }
}

@MainActor
final class FlightStore: ObservableObject {
    @Published private(set) var book = FlightBook()
    @Published private(set) var config = CloudConfig()
    @Published private(set) var preferences: [String: String] = [:]
    @Published private(set) var loadError: String?
    @Published private(set) var queryLoadError: String?
    @Published private(set) var cloudLoadError: String?
    @Published private(set) var syncing = false
    @Published private(set) var syncIssue: String?
    @Published private(set) var lastSync: Date?
    @Published var notice: Notice?

    private(set) var base = Catalog()
    private var localizedBase = Catalog()
    private(set) var catalog = Catalog()
    private(set) var stats = Insights([], in: Catalog())
    let disk: FlightDisk
    let lookup = FlightLookup()
    private var queued: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var notification: Task<Void, Never>?
    private var revision = 0
    private var isActive = false
    private var legacyToken = false
    var flights: [Flight] { book.flights }
    var vfKey: String { preferences["vfKey"] ?? "" }
    var adbKey: String { preferences["apiKey"] ?? "" }

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        var undo: Flight?
    }

    init(disk: FlightDisk = .standard) {
        self.disk = disk
        load()
    }

    func load() {
        do {
            guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "json") else {
                throw FlightError(L("找不到机场数据库，请重新安装完整版本"))
            }
            base = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
            // Apply translations before merging personal entries. Keep country identifiers stable for statistics.
            localizedBase.airports = base.airports.mapValues { item in
                var airport = item
                airport.name = L(item.name)
                airport.city = L(item.city)
                return airport
            }
            localizedBase.airlines = base.airlines.mapValues { item in
                var airline = item
                airline.name = L(item.name)
                airline.short = L(item.short)
                return airline
            }
            var data = try disk.read("flightlog.json", default: FlightBook())
            data.recalculate(using: base)
            replace(data)
            loadError = nil
            loadServices()
        } catch {
            loadError = error.localizedDescription
        }
    }

    // A damaged service preference or a locked keychain must not put the log in recovery mode.
    func loadServices() {
        do {
            var prefs = try disk.read("settings.json", default: [String: String]())
            for key in ["vfKey", "apiKey"] where prefs[key] == nil {
                prefs[key] = try Vault.read(key)
            }
            preferences = prefs
            queryLoadError = nil
        } catch {
            queryLoadError = L("无法读取航班查询设置。{0}", "\(error.localizedDescription)")
        }
        do {
            var account = try disk.read("local.json", default: CloudConfig())
            legacyToken = account.token != nil
            if account.token == nil { account.token = try Vault.read("github") }
            config = account
            cloudLoadError = nil
        } catch {
            cloudLoadError = L("无法读取同步设置。{0}", "\(error.localizedDescription)")
        }
        if isActive { schedule(after: 0) }
    }

    func recover(_ url: URL) throws {
        let restored = try JSONDecoder().decode(FlightBook.self, from: Data(contentsOf: url))
        try disk.write(restored, to: "flightlog.json")
        load()
    }

    private func replace(_ value: FlightBook) {
        catalog = value.catalog(base: localizedBase)
        stats = Insights(value.flights, in: catalog)
        book = value
        revision += 1
    }

    func commit(_ value: FlightBook, synchronize: Bool = true) throws {
        guard loadError == nil else { throw FlightError(L("无法写入，请先恢复本机数据")) }
        var next = value
        if synchronize { next.stampChanges(from: book) }
        try next.validate()
        if next.customAirports != book.customAirports || !synchronize { next.recalculate(using: base) }
        try disk.write(next, to: "flightlog.json")
        replace(next)
        if synchronize { schedule() }
    }

    func save(_ input: Flight, editing: Bool, originalStamp: String) throws -> Flight {
        if editing {
            guard let current = flights.first(where: { $0.id == input.id }) else { throw FlightError(L("此航段已经被删除")) }
            guard current.updatedAt == originalStamp else { throw FlightError(L("此航段已在其他设备更新，请重新打开编辑")) }
        }
        var flight = input
        flight.num = input.num.compactCode
        flight.airline = input.airline.compactCode
        flight.airlineName = book.customAirlines[flight.airline]?.name ?? base.carrier(flight).name
        flight.reg = input.reg.trimmed.uppercased()
        flight.seat = input.seat.trimmed.uppercased()
        flight.aircraft = input.aircraft.trimmed
        flight.note = input.note.trimmed
        try flight.validate(in: catalog)
        flight.calculate(in: catalog)
        var next = book
        next.put(flight)
        try commit(next)
        return flight
    }

    func remove(_ flight: Flight) throws {
        var next = book
        next.remove(flight.id)
        try commit(next)
        show(L("已删除 {0} · {1} → {2}", "\(flight.num)", "\(flight.dep)", "\(flight.arr)"), undo: flight)
    }

    func cacheLogo(for code: String) {
        guard let carrier = book.customAirlines[code], carrier.logo == nil,
              Bundle.main.url(forResource: code, withExtension: "png", subdirectory: "airlines") == nil else { return }
        Task {
            guard let image = try? await lookup.logo(code), book.customAirlines[code] == carrier else { return }
            var next = book
            next.customAirlines[code]?.logo = image
            // The carrier was already committed. Offline use falls back to its code badge.
            try? commit(next)
        }
    }

    func undo(_ flight: Flight) {
        do {
            guard !flights.contains(where: { $0.id == flight.id }) else { throw FlightError(L("航段已恢复")) }
            var next = book
            next.put(flight)
            try commit(next)
            show(L("已恢复 {0}", "\(flight.num)"))
        } catch { show(error.localizedDescription) }
    }

    func show(_ title: String, undo: Flight? = nil) {
        notification?.cancel()
        notice = Notice(title: title, undo: undo)
        notification = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(undo == nil ? 3 : 7)) } catch { return }
            self?.notice = nil
        }
    }

    func saveKeys(vf: String, adb: String) throws {
        try Vault.save(vf.trimmed, for: "vfKey")
        try Vault.save(adb.trimmed, for: "apiKey")
        var next = preferences
        next["vfKey"] = vf.trimmed
        next["apiKey"] = adb.trimmed
        try disk.write(SharedSettings(next, timestamp: "").vals, to: "settings.json")
        preferences = next
        queryLoadError = nil
    }

    func saveCloud(_ value: CloudConfig) throws {
        var next = value
        if next.repo != config.repo { next.settingsTs = "" }
        if next.token != config.token || legacyToken {
            try Vault.save(next.token ?? "", for: "github")
        }
        try disk.write(next.publicPart, to: "local.json")
        cloudLoadError = nil
        legacyToken = false
        queued?.cancel()
        active?.cancel()
        active = nil
        syncing = false
        lastSync = nil
        syncIssue = nil
        config = next
        schedule(after: 0)
    }

    func foreground(_ enabled: Bool) {
        isActive = enabled
        if enabled && (queryLoadError != nil || cloudLoadError != nil) { loadServices() }
        else if enabled { schedule(after: 0) }
        else { queued?.cancel() }
    }

    private func schedule(after seconds: Double = 2.5) {
        guard config.ready, isActive, loadError == nil, cloudLoadError == nil else { return }
        queued?.cancel()
        queued = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.sync()
        }
    }

    func sync() {
        guard config.ready, loadError == nil, cloudLoadError == nil, !syncing else { return }
        let account = config
        let start = revision
        let local = book
        let prefs = SharedSettings(preferences, timestamp: account.settingsTs)
        syncing = true
        syncIssue = nil
        active = Task { [weak self] in
            do {
                let result = try await GitHub(config: account).synchronize(local, settings: prefs)
                guard let self, !Task.isCancelled else { return }
                let changedLocally = self.revision != start
                let merged = changedLocally ? self.book.merged(with: result.book) : result.book
                if merged != self.book { try self.commit(merged, synchronize: false) }
                if result.settings != prefs {
                    var next = account
                    next.settingsTs = result.settings.updatedAt
                    let shared = result.settings.vals
                    if shared != prefs.vals {
                        // Preserve old query keys until their explicit migration to the keychain.
                        var diskPrefs = try self.disk.read("settings.json", default: [String: String]())
                        diskPrefs["panDir"] = shared["panDir"]
                        try self.disk.write(diskPrefs, to: "settings.json")
                        self.preferences["panDir"] = shared["panDir"]
                    }
                    try self.disk.write(self.legacyToken ? next : next.publicPart, to: "local.json")
                    self.config = next
                }
                self.lastSync = Date()
                self.syncing = false
                if changedLocally { self.schedule() }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.syncing = false
                self.syncIssue = error.localizedDescription
                self.schedule(after: 15)
            }
        }
    }
}
