import SwiftUI

struct AirportChooser: View {
    var selection: Binding<String>?
    var suggestion: Airport?
    @EnvironmentObject private var store: FlightStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var edit: Airport?
    @State private var picked: String?

    var body: some View {
        List {
            let code = selection?.wrappedValue ?? ""
            if !code.isEmpty && store.catalog.airports[code] == nil {
                Button { add(code) } label: { Label(L("收录 {0}", "\(code)"), systemImage: "plus.circle.fill") }
            }
            if query.isEmpty, !store.stats.airports.isEmpty {
                Section(L("常用")) {
                    ForEach(store.stats.airports.prefix(5)) { group in
                        if let ap = store.catalog.airports[group.id] { row(ap) }
                    }
                }
            }
            Section(L("机场库")) {
                ForEach(store.catalog.matchingAirports(query)) { ap in row(ap) }
                Button { add(query.compactCode) } label: { Label(L("添加机场"), systemImage: "plus.circle") }
            }
        }
        .sheetSurface()
        .navigationTitle(selection == nil ? L("机场库") : L("选择机场"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: L("三字码、城市、国家或地区"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { add(query.compactCode) } label: { Label(L("添加机场"), systemImage: "plus") }
            }
        }
        .sheet(item: $edit, onDismiss: {
            if let picked, let selection { selection.wrappedValue = picked; dismiss() }
        }) { airport in
            NavigationStack { AirportEditor(start: airport) { picked = $0 } }
        }
    }

    private func add(_ code: String) {
        if let suggestion, suggestion.code == code { edit = suggestion }
        else {
            edit = Airport(code: code.matches("^[A-Z]{3}$") ? code : "", name: "", city: "", country: "",
                           lat: 0, lon: 0, tz: .hours(0), custom: true)
        }
    }

    private func row(_ ap: Airport) -> some View {
        HStack {
            Button {
                if let selection { selection.wrappedValue = ap.code; dismiss() }
                else if ap.custom == true { edit = ap }
            } label: {
                HStack(spacing: 12) {
                    Text(ap.code).font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(Color.sky)
                        .frame(width: 50, height: 36).background(Color.sky.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ap.name).foregroundStyle(.primary)
                        Text([ap.city, ap.displayCountry].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selection?.wrappedValue == ap.code { Image(systemName: "checkmark") }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if store.book.customAirports[ap.code] != nil {
                Button { edit = ap } label: { Label(L("编辑"), systemImage: "pencil").labelStyle(.iconOnly) }.buttonStyle(.borderless)
            }
        }
    }
}

private struct AirportEditor: View {
    @EnvironmentObject private var store: FlightStore
    @Environment(\.dismiss) private var dismiss
    @State private var item: Airport
    @State private var lat: String
    @State private var lon: String
    @State private var zone: String
    @State private var busy = false
    @State private var error: String?
    let onSave: (String) -> Void
    let initialCode: String

    init(start: Airport, onSave: @escaping (String) -> Void) {
        _item = State(initialValue: start)
        initialCode = start.code
        _lat = State(initialValue: start.name.isEmpty ? "" : String(start.lat))
        _lon = State(initialValue: start.name.isEmpty ? "" : String(start.lon))
        switch start.tz {
        case .hours(let value): _zone = State(initialValue: start.name.isEmpty ? "" : String(value))
        case .name(let id): _zone = State(initialValue: id)
        }
        self.onSave = onSave
    }

    private var editing: Bool { store.book.customAirports[initialCode] != nil }

    var body: some View {
        Form {
            Section {
                TextField(L("机场三字码"), text: $item.code).inputCode().disabled(editing)
                if !store.vfKey.isEmpty {
                    Button(busy ? L("正在查找…") : L("从飞常准填写机场信息")) { Task { await lookup() } }
                        .disabled(busy || item.code.compactCode.count != 3)
                }
                TextField(L("机场名称"), text: $item.name)
                TextField(L("城市"), text: $item.city)
                TextField(L("国家或地区"), text: $item.country)
            } header: { SectionLabel(label: L("机场资料"), symbol: "airplane.circle") }
            Section {
                TextField(L("纬度，北纬为正"), text: $lat).keyboardType(.numbersAndPunctuation)
                TextField(L("经度，东经为正"), text: $lon).keyboardType(.numbersAndPunctuation)
                TextField(L("时区，例如 8 或 Asia/Shanghai"), text: $zone).textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { SectionLabel(label: L("坐标与时区"), symbol: "location") }
            footer: { Text(L("建议填写时区名称，以便计算夏令时。也可以填写相对 UTC 的小时数，支持负数和小数。")) }
        }
        .sheetSurface()
        .navigationTitle(editing ? L("编辑机场") : L("添加机场")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { CloseSheet() }
            ToolbarItem(placement: .confirmationAction) { Button(L("保存"), action: save).disabled(busy) }
        }
        .trouble($error)
    }

    private func lookup() async {
        let code = item.code.compactCode
        busy = true
        defer { busy = false }
        do {
            let value = try await store.lookup.airport(code, key: store.vfKey)
            guard code == item.code.compactCode else { return }
            item = value
            lat = String(value.lat)
            lon = String(value.lon)
            if case .hours(let hours) = value.tz { zone = String(hours) }
        } catch { self.error = error.localizedDescription }
    }

    private func save() {
        do {
            let code = item.code.compactCode
            guard editing || store.catalog.airports[code] == nil else { throw FlightError(L("此机场已收录")) }
            guard code.matches("^[A-Z]{3}$") || editing else { throw FlightError(L("请填写机场三字码")) }
            guard let y = Double(lat.trimmed), let x = Double(lon.trimmed) else { throw FlightError(L("请填写经纬度")) }
            var entry = item
            entry.code = code
            entry.name = item.name.trimmed
            entry.lat = y
            entry.lon = x
            if let offset = Double(zone.trimmed), (-14...14).contains(offset) { entry.tz = .hours(offset) }
            else if TimeZone(identifier: zone.trimmed) != nil { entry.tz = .name(zone.trimmed) }
            else { throw FlightError(L("请检查时区")) }
            entry.custom = true
            try entry.validate()
            var next = store.book
            next.customAirports[code] = entry
            try store.commit(next)
            onSave(code)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct CarrierChoice: Identifiable {
    let id: String
}

struct CarrierChooser: View {
    var selection: Binding<String>?
    var suggestedName = ""
    @EnvironmentObject private var store: FlightStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var edit: CarrierChoice?
    @State private var picked: String?

    private var results: [String] {
        let carriers = store.catalog.airlines
        let code = search.trimmed.uppercased()
        return carriers.keys.filter { key in
            guard let item = carriers[key] else { return false }
            return code.isEmpty || [key, item.name, item.short].contains { $0.uppercased().contains(code) }
        }.sorted()
    }

    var body: some View {
        List {
            if search.isEmpty && !store.stats.airlines.isEmpty {
                Section(L("常乘航司")) { ForEach(store.stats.airlines.prefix(5)) { group in row(group.id) } }
            }
            Section(L("全部航司")) {
                ForEach(results, id: \.self) { code in row(code) }
                Button { add() } label: { Label(L("添加航空公司"), systemImage: "plus.circle") }
            }
        }
        .sheetSurface()
        .navigationTitle(selection == nil ? L("航司与配色") : L("选择航空公司")).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: L("航司名称、简称或二字码"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button { add() } label: { Label(L("添加航司"), systemImage: "plus") } }
        }
        .sheet(item: $edit, onDismiss: {
            if let picked, let selection { selection.wrappedValue = picked; dismiss() }
        }) { choice in
            NavigationStack {
                CarrierEditor(code: choice.id, suggestedName: choice.id == selection?.wrappedValue ? suggestedName : "",
                              standalone: true) { picked = $0 }
            }
        }
    }

    private func add() {
        let code = search.compactCode.or(selection?.wrappedValue ?? "")
        edit = CarrierChoice(id: code.matches("^[A-Z0-9]{2}$") && store.catalog.airlines[code] == nil ? code : "")
    }

    private func row(_ code: String) -> some View {
        let carrier = store.catalog.carrier(code)
        return Button {
            if let selection { selection.wrappedValue = code; dismiss() }
            else { edit = CarrierChoice(id: code) }
        } label: {
            HStack(spacing: 12) {
                CarrierMark(code: code, carrier: carrier)
                VStack(alignment: .leading, spacing: 3) {
                    Text(carrier.name)
                    Text(code + " · " + carrier.short).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Capsule().fill(carrier.stripe).frame(width: 34, height: 8)
                if selection?.wrappedValue == code { Image(systemName: "checkmark").foregroundStyle(Color.sky) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct CarrierEditor: View {
    let code: String
    var suggestedName = ""
    var standalone = false
    var onSave: ((String) -> Void)?
    @EnvironmentObject private var store: FlightStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var key = ""
    @State private var name = ""
    @State private var short = ""
    @State private var primary = Color.ice
    @State private var secondary = Color.orange
    @State private var dual = false
    @State private var logo: String?
    @State private var downloadLogo = true
    @State private var error: String?
    @State private var fetching = false
    @State private var initialized = false

    private var builtin: Bool { store.base.airlines[code] != nil }
    private var preview: Airline {
        Airline(name: name, short: short.or(name), color: primary.rgb, color2: dual ? secondary.rgb : nil, logo: logo)
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 18) {
                    CarrierMark(code: key.compactCode, carrier: preview, size: 50)
                    RouteTrace(carrier: preview, progress: 0.66).frame(height: 26)
                    Text(key.compactCode.or("··")).font(.title2.bold())
                }.padding(.vertical, 14)
            }.listRowBackground(Color.deck)
            Section(L("航空公司")) {
                TextField(L("二字码，例如 3U"), text: $key).inputCode().disabled(!code.isEmpty && code.matches("^[A-Z0-9]{2}$"))
                TextField(L("航司全称"), text: $name).disabled(builtin)
                TextField(L("简称"), text: $short).disabled(builtin)
                if !builtin {
                    Button(fetching ? L("正在加载…") : L("获取航司标志")) { Task { await fetchLogo() } }
                        .disabled(fetching || !key.compactCode.matches("^[A-Z0-9]{2}$"))
                    if logo == nil && store.book.customAirlines[code] == nil {
                        Toggle(L("保存时从 Kiwi 获取标志"), isOn: $downloadLogo)
                    }
                }
            }
            Section {
                ColorPicker(L("主色"), selection: $primary, supportsOpacity: false)
                Toggle(L("双配色"), isOn: $dual.animation(reduced ? nil : .easeInOut(duration: 0.22)))
                if dual { ColorPicker(L("辅助色"), selection: $secondary, supportsOpacity: false) }
                if !code.isEmpty { Button(L("恢复默认颜色")) { reset() } }
            } header: { SectionLabel(label: L("航线颜色"), symbol: "paintpalette") }
            footer: { Text(L("保存后，地图、日志和统计会一起更新。")) }
        }
        .sheetSurface()
        .navigationTitle(code.isEmpty ? L("添加航司") : L("航司资料")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if standalone { ToolbarItem(placement: .cancellationAction) { CloseSheet() } }
            ToolbarItem(placement: .confirmationAction) { Button(L("保存"), action: save).disabled(fetching) }
        }
        .trouble($error)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            let value = store.catalog.carrier(code, suggestedName)
            key = code
            name = code.isEmpty ? suggestedName : value.name
            short = code.isEmpty ? "" : value.short
            logo = value.logo
            primary = value.tint
            secondary = value.color2 == nil ? .orange : value.second
            dual = value.color2 != nil
        }
    }

    private func reset() {
        let item = store.base.airlines[code] ?? store.book.customAirlines[code] ?? .fallback(code, name: name)
        primary = item.tint
        secondary = item.color2 == nil ? .orange : item.second
        dual = item.color2 != nil
    }

    private func fetchLogo() async {
        fetching = true
        let requested = key.compactCode
        defer { fetching = false }
        do {
            let data = try await store.lookup.logo(requested)
            if requested == key.compactCode { logo = data }
        } catch { self.error = error.localizedDescription }
    }

    private func save() {
        do {
            let id = key.compactCode
            guard id.matches("^[A-Z0-9]{2}$"), !name.trimmed.isEmpty else { throw FlightError(L("请填写二字码和航司名称")) }
            guard id == code || store.catalog.airlines[id] == nil else { throw FlightError(L("该二字码已收录")) }
            var next = store.book
            if !builtin {
                let original = next.customAirlines[code]
                if !code.isEmpty && code != id {
                    next.customAirlines[code] = nil
                    next.airlineColors[code] = nil
                    next.airlineColors2[code] = nil
                }
                next.customAirlines[id] = Airline(name: name.trimmed, short: short.trimmed.or(name.trimmed),
                                                   color: original?.color ?? primary.rgb, logo: logo, custom: true)
                for i in next.flights.indices where !code.isEmpty && next.flights[i].airline == code {
                    if id != code || next.flights[i].airlineName != name.trimmed {
                        next.flights[i].airline = id
                        next.flights[i].airlineName = name.trimmed
                        next.flights[i].updatedAt = Clock.stamp()
                    }
                }
            }
            let base = store.base.airlines[id] ?? next.customAirlines[id]
            next.airlineColors[id] = primary.rgb == base?.color.uppercased() ? nil : primary.rgb
            next.airlineColors2[id] = dual ? secondary.rgb : nil
            let fetch = !builtin && downloadLogo && logo == nil && store.book.customAirlines[code] == nil
            try store.commit(next)
            if fetch {
                store.cacheLogo(for: id)
            }
            onSave?(id)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
