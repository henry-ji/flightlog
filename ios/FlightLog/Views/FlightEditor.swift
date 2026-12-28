import SwiftUI

struct FlightEditor: View {
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var flight: Flight
    @State private var error: String?
    @State private var request: UUID?
    @State private var result = ""
    @State private var airportHints: [String: Airport] = [:]
    @State private var discard = false
    @State private var autoCarrier = true
    @State private var rotating = false
    @State private var activeTime: TimeField?
    @State private var original: Flight
    private let editing: Bool

    init(existing: Flight? = nil) {
        let start = existing ?? Flight()
        _original = State(initialValue: start)
        editing = existing != nil
        _flight = State(initialValue: start)
    }

    private var preview: Flight {
        var next = flight
        next.durationMin = 0
        next.distanceKm = 0
        next.calculate(in: store.catalog)
        return next
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 16) {
                        Itinerary(flight: preview, catalog: store.catalog, animated: true)
                        if preview.distanceKm > 0 {
                            HStack {
                                Text("\(preview.distanceKm.formatted()) km")
                                Spacer()
                                if let delay = preview.arrDelayMin { DelayLabel(minutes: delay) }
                                else { Text(flight.date) }
                            }.font(.caption.bold()).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 8)
                }.listRowBackground(Color.deck)
                basics
                endpoints
                times
                extra
            }
            .sheetSurface()
            .navigationTitle(editing ? L("编辑航班") : L("记录航班")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) {
                        if original == flight { dismiss() } else { discard = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存"), action: save).tint(.sky).disabled(request != nil)
                }
            }
            .interactiveDismissDisabled(flight != original)
            .confirmationDialog(L("放弃尚未保存的航班信息？"), isPresented: $discard, titleVisibility: .visible) {
                Button(L("放弃修改"), role: .destructive) { dismiss() }
                Button(L("继续填写"), role: .cancel) {}
            }
            .trouble($error)
            .task(id: request) {
                if let id = request { await search(id) }
            }
            .sheet(item: $activeTime) { field in
                TimeSheet(title: L(field.rawValue), value: $flight[dynamicMember: field.path])
                    .presentationDetents([.height(340), .large])
            }
        }
    }

    private var basics: some View {
        Section {
            HStack {
                Text(L("航班号"))
                TextField("CA981", text: $flight.num)
                    .inputCode().multilineTextAlignment(.trailing)
                    .onChange(of: flight.num) { value in
                        guard !editing, autoCarrier else { return }
                        let code = String(value.compactCode.prefix(2))
                        flight.airline = store.catalog.airlines[code] == nil ? "" : code
                    }
            }
            DatePicker(L("起飞日期"), selection: Binding(get: { Clock.date(flight.date) ?? Date() },
                                                   set: { flight.date = Clock.day($0) }), displayedComponents: .date)
            Button {
                if request != nil { request = nil }
                else { request = UUID() }
            } label: {
                HStack {
                    if request != nil { ProgressView() }
                    Label(request == nil ? L("查询并填入航班") : L("取消查询"), systemImage: request == nil ? "sparkle.magnifyingglass" : "xmark")
                    Spacer()
                    Text(!store.vfKey.isEmpty ? L("飞常准") : !store.adbKey.isEmpty ? "AeroDataBox" : L("未配置"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !result.isEmpty { Text(result).font(.caption).foregroundStyle(Color.positive) }
            NavigationLink {
                CarrierChooser(selection: Binding(get: { flight.airline }, set: { code in
                    autoCarrier = false
                    flight.airline = code
                    flight.airlineName = store.catalog.carrier(code).name
                }), suggestedName: flight.airlineName)
            } label: {
                HStack {
                    Text(L("航空公司"))
                    Spacer()
                    if flight.airline.isEmpty { Text(L("选择航司")).foregroundStyle(.secondary) }
                    else {
                        let carrier = store.catalog.carrier(flight)
                        CarrierMark(code: flight.airline, carrier: carrier, size: 25)
                        Text(carrier.short + " · " + flight.airline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            if !flight.airline.isEmpty {
                NavigationLink {
                    CarrierEditor(code: flight.airline, suggestedName: flight.airlineName) { code in
                        autoCarrier = false
                        flight.airline = code
                        flight.airlineName = store.catalog.carrier(code).name
                        // A local carrier rename also updates existing flights. Accept that
                        // change only when the rest of the record still matches this draft.
                        if editing, let saved = store.flights.first(where: { $0.id == original.id }) {
                            var renamed = original
                            renamed.airline = code
                            renamed.airlineName = flight.airlineName
                            renamed.updatedAt = saved.updatedAt
                            if renamed == saved { original = saved }
                        }
                    }
                } label: {
                    HStack {
                        Text(L("航司资料与配色"))
                        Spacer()
                        Capsule().fill(store.catalog.carrier(flight).stripe).frame(width: 56, height: 9)
                    }
                }
            }
        } header: { SectionLabel(label: L("航班"), symbol: "airplane") }
        footer: {
            if store.vfKey.isEmpty && store.adbKey.isEmpty {
                Text(L("可手动录入。在设置中添加查询密钥后，可自动填写计划和实际起降时间。"))
            } else { Text(L("查询会替换机场、起降时间及机型信息，保留座位、舱位和备注。")) }
        }
    }

    private var endpoints: some View {
        Section {
            airportLink(L("出发"), code: $flight.dep)
            airportLink(L("到达"), code: $flight.arr)
            Button {
                let from = flight.dep, terminal = flight.depTerminal
                flight.dep = flight.arr
                flight.arr = from
                flight.depTerminal = flight.arrTerminal
                flight.arrTerminal = terminal
                rotating.toggle()
            } label: {
                HStack {
                    Image(systemName: "arrow.up.arrow.down").rotationEffect(.degrees(rotating && !reduced ? 180 : 0))
                        .animation(.spring(response: 0.38, dampingFraction: 0.7), value: rotating)
                    Text(L("交换起降机场"))
                }
            }.disabled(flight.dep.isEmpty && flight.arr.isEmpty)
        } header: { SectionLabel(label: L("航线"), symbol: "point.topleft.down.curvedto.point.bottomright.up") }
    }

    private func airportLink(_ label: String, code: Binding<String>) -> some View {
        let current = code.wrappedValue
        let airport = store.catalog.airports[current]
        return NavigationLink {
            AirportChooser(selection: code, suggestion: airportHints[current])
        } label: {
            HStack {
                Text(label)
                Spacer()
                if current.isEmpty { Text(L("选择机场")).foregroundStyle(.secondary) }
                else {
                    Text(airport?.place ?? L("待收录")).foregroundStyle(airport == nil ? Color.late : .secondary)
                    Text(current).bold().monospaced()
                }
            }
        }
    }

    private var times: some View {
        let offset = flight.timetable(in: store.catalog).offset
        return Section {
            ForEach(TimeField.allCases) { field in
                let value = flight[keyPath: field.path]
                Button { activeTime = field } label: {
                    HStack {
                        Text(L(field.rawValue)).foregroundStyle(.primary)
                        Spacer()
                        if field == .arrival, offset != 0 {
                            Text((offset > 0 ? "+" : "") + L("{0} 天", "\(offset)")).font(.caption).foregroundStyle(Color.late)
                        }
                        Text(value.or(field.optional ? L("选填") : L("选择时间")))
                            .font(.body.monospacedDigit()).foregroundStyle(value.isEmpty ? Color.secondary : Color.sky)
                            .padding(.horizontal, 10).padding(.vertical, 6).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                    }
                }.buttonStyle(.plain)
            }
        } header: { SectionLabel(label: L("起降时刻"), symbol: "clock") }
        footer: { Text(L("均为机场当地时间。根据时区自动推算到达日期。")) }
    }

    private var extra: some View {
        Section {
            input(L("机型"), "A350-900", $flight.aircraft)
            input(L("注册号"), "B-1234", $flight.reg)
            Picker(L("舱位"), selection: $flight.cabin) {
                let cabins = ["经济舱", "超级经济舱", "商务舱", "头等舱"]
                ForEach(cabins, id: \.self) { Text(L($0)).tag($0) }
                if !cabins.contains(flight.cabin) { Text(L(flight.cabin)).tag(flight.cabin) }
            }
            input(L("座位"), "48K", $flight.seat)
            DisclosureGroup(L("航站楼与客票")) {
                input(L("出发航站楼"), "T2", optional(\.depTerminal))
                input(L("到达航站楼"), "T1", optional(\.arrTerminal))
                input(L("实际承运航司"), "CA", optional(\.operatingAirline))
                input(L("经停机场"), "XIY", optional(\.stopover))
                input(L("子舱位代码"), "Y", optional(\.bookingClass))
                HStack {
                    Text(L("票价"))
                    TextField(L("选填"), value: $flight.price, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
            }
            TextField(L("记录旅途中的小事…"), text: $flight.note, axis: .vertical).lineLimit(3...8)
        } header: { SectionLabel(label: L("乘机信息"), symbol: "ticket") }
    }

    private func optional(_ path: WritableKeyPath<Flight, String?>) -> Binding<String> {
        Binding(get: { flight[keyPath: path] ?? "" }, set: { flight[keyPath: path] = $0.isEmpty ? nil : $0 })
    }

    private func input(_ title: String, _ placeholder: String, _ value: Binding<String>) -> some View {
        HStack { Text(title); TextField(placeholder, text: value).inputCode().multilineTextAlignment(.trailing) }
    }

    private func search(_ id: UUID) async {
        let num = flight.num, day = flight.date
        defer { if request == id { request = nil } }
        do {
            let response = try await store.lookup.flight(num, date: day, vf: store.vfKey, adbKey: store.adbKey)
            guard !Task.isCancelled, request == id, flight.num == num, flight.date == day else { return }
            let data = response.flight
            autoCarrier = false
            flight.num = data.num
            flight.airline = data.airline
            flight.airlineName = data.airlineName
            flight.dep = data.dep
            flight.arr = data.arr
            flight.depTime = data.depTime
            flight.arrTime = data.arrTime
            flight.depTimeAct = data.depTimeAct
            flight.arrTimeAct = data.arrTimeAct
            flight.depTerminal = data.depTerminal
            flight.arrTerminal = data.arrTerminal
            flight.aircraft = data.aircraft
            flight.reg = data.reg
            result = [response.source, response.status, response.cached ? L("来自缓存") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
            for code in [data.dep, data.arr] where store.catalog.airports[code] == nil && !store.vfKey.isEmpty {
                guard !Task.isCancelled else { return }
                airportHints[code] = try? await store.lookup.airport(code, key: store.vfKey)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            if !Task.isCancelled && request == id { self.error = error.localizedDescription }
        }
    }

    private func save() {
        do {
            let saved = try store.save(flight, editing: editing, originalStamp: original.updatedAt)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
            if !editing {
                if navigation.tab == .map { navigation.locate(saved) }
                store.show(L("已记录 {0} · {1} → {2}", "\(saved.num)", "\(saved.dep)", "\(saved.arr)"))
            }
        } catch { self.error = error.localizedDescription }
    }
}

private enum TimeField: String, Identifiable, CaseIterable {
    case departure = "计划起飞", arrival = "计划到达", tookOff = "实际起飞", landed = "实际到达"
    var id: Self { self }
    var optional: Bool { self == .tookOff || self == .landed }
    var path: WritableKeyPath<Flight, String> {
        switch self {
        case .departure: return \.depTime
        case .arrival: return \.arrTime
        case .tookOff: return \.depTimeAct
        case .landed: return \.arrTimeAct
        }
    }
}

private struct TimeSheet: View {
    let title: String
    @Binding var value: String
    @Environment(\.dismiss) private var dismiss
    @State private var time = Date()

    var body: some View {
        NavigationStack {
            VStack {
                DatePicker(title, selection: $time, displayedComponents: .hourAndMinute).datePickerStyle(.wheel).labelsHidden()
                Button(L("清空时间"), role: .destructive) { value = ""; dismiss() }.disabled(value.isEmpty)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseSheet() }
                ToolbarItem(placement: .confirmationAction) { Button(L("确定")) { value = Clock.time(time); dismiss() } }
            }
            .onAppear { time = Clock.date("2001-01-01", value.or("12:00")) ?? Date() }
        }
    }
}
