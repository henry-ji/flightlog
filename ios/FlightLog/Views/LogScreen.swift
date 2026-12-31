import SwiftUI

struct LogScreen: View {
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @State private var query = FlightQuery()
    @Environment(\.accessibilityReduceMotion) private var reduced

    @Environment(\.flightWorkspace) private var layout
    @State private var selection: String?

    var body: some View {
        if layout.wide {
            let results = query.results(store.flights, in: store.catalog)
            let current = results.first { $0.id == selection } ?? results.first
            HStack(spacing: 0) {
                FlightSidebar(query: $query, results: results, selected: current?.id) { flight in
                    selection = flight.id
                }
                .frame(width: layout.sidebar).padding(12)
                NavigationStack {
                    Group {
                        if let current {
                            DetailScreen(id: current.id, root: false, preview: true).id(current.id)
                        } else {
                            SkyBackground().overlay {
                                Image(systemName: "airplane").font(.system(size: 68))
                                    .foregroundStyle(.secondary).accessibilityHidden(true)
                            }.navigationTitle(L("飞行日志"))
                        }
                    }.toolbar { PageActions() }
                }
            }.background(SkyBackground())
        } else {
            compactLog
        }
    }

    private var compactLog: some View {
        NavigationStack {
            let results = query.results(store.flights, in: store.catalog)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if store.flights.isEmpty {
                        EmptySky(title: L("还没有飞行记录"), subtitle: L("记下第一段航程，在地图上点亮航线。"), actionTitle: L("记录航班")) {
                            navigation.sheet = .newFlight
                        }.frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        FlightFilters(query: $query)
                        if results.isEmpty {
                            EmptySky(title: L("没有匹配的航班"), subtitle: L("换个关键词，或清除筛选条件。"), actionTitle: L("清除筛选")) {
                                query = FlightQuery()
                            }.frame(maxWidth: .infinity)
                        } else {
                            HStack {
                                Text(L("{0} 段航程", "\(results.count)"))
                                Spacer()
                                Text("\(results.reduce(0) { $0 + $1.distanceKm }.formatted()) km")
                            }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 4)
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, f in
                                Button { navigation.sheet = .detail(f.id) } label: {
                                    FlightTicket(flight: f, catalog: store.catalog)
                                }
                                .buttonStyle(PressStyle())
                                .contextMenu {
                                    Button { navigation.sheet = .detail(f.id) } label: { Label(L("航班详情"), systemImage: "ticket") }
                                    Button { navigation.locate(f) } label: { Label(L("在地图上查看"), systemImage: "map") }
                                        .disabled(store.catalog.airports[f.dep] == nil || store.catalog.airports[f.arr] == nil)
                                }
                                .liftIn(index < 5 ? index : 0)
                            }
                        }
                    }
                }.page().padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .animation(reduced ? nil : .easeInOut(duration: 0.25), value: query.sort)
            .background(SkyBackground())
            .navigationTitle(L("飞行日志"))
            .searchable(text: $query.search, prompt: L("航班、城市、机场、机型或机号"))
            .toolbar { PageActions() }
        }
    }

}

private struct FlightFilters: View {
    @EnvironmentObject private var store: FlightStore
    @Binding var query: FlightQuery

    var body: some View {
        ViewThatFits(in: .horizontal) {
            filterRow(compact: false).fixedSize(horizontal: true, vertical: false)
            filterRow(compact: true)
        }
    }

    private func filterRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            Menu {
                Picker(L("年份"), selection: $query.year) {
                    Text(L("全部年份")).tag("")
                    ForEach(store.stats.periods.reversed()) { year in Text(year.id + L(" 年")).tag(year.id) }
                }
            } label: { chip(query.year.or(compact ? L("年份") : L("全部年份")), "calendar", !query.year.isEmpty, compact) }
            Menu {
                Picker(L("航司"), selection: $query.airline) {
                    Text(L("全部航司")).tag("")
                    ForEach(store.stats.airlines) { item in
                        Text(store.catalog.carrier(item.id).name + " · " + item.id).tag(item.id)
                    }
                }
            } label: {
                let name = query.airline.isEmpty ? (compact ? L("航司") : L("全部航司")) : store.catalog.carrier(query.airline).short
                chip(name, "airplane", !query.airline.isEmpty, compact)
            }
            Menu {
                Picker(L("排序"), selection: $query.sort) {
                    ForEach(FlightSort.allCases) { option in Text(L(option.rawValue)).tag(option) }
                }
            } label: { chip(L(query.sort.rawValue), "arrow.up.arrow.down", query.sort != .newest, compact) }
        }
    }

    private func chip(_ title: String, _ symbol: String, _ selected: Bool, _ compact: Bool) -> some View {
        Label(title, systemImage: symbol).font(compact ? .footnote.bold() : .subheadline.weight(.medium))
            .lineLimit(1).minimumScaleFactor(0.72)
            .padding(.horizontal, compact ? 9 : 13).padding(.vertical, 10)
            .frame(maxWidth: compact ? .infinity : nil)
            .foregroundStyle(selected ? Color.sky : Color.primary)
            .background(selected ? Color.sky.opacity(0.14) : Color.deck, in: Capsule())
            .frame(minHeight: 44)
    }
}

struct FlightTicket: View {
    let flight: Flight
    let catalog: Catalog
    var mapGlass = false
    var body: some View {
        let airline = catalog.carrier(flight)
        VStack(spacing: 15) {
            HStack(spacing: 9) {
                CarrierMark(code: flight.airline, carrier: airline)
                Text(flight.num).font(.system(.headline, design: .rounded).bold())
                Text(airline.short).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 2)
                Text(flight.date).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.75)
            Itinerary(flight: flight, catalog: catalog)
            HStack {
                Text(flight.depTime.or("—"))
                Spacer()
                if let delay = flight.arrDelayMin { DelayLabel(minutes: delay) }
                else { Text(flight.distanceKm.formatted() + " km").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text(flight.arrTime.or("—"))
            }.font(.system(.headline, design: .rounded).monospacedDigit())
            Rectangle().fill(.clear).frame(height: 1)
                .overlay { Rectangle().stroke(.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 0.5, dash: [4,4])) }
            HStack(spacing: 10) {
                Label(flight.aircraft.or(L("机型未记录")), systemImage: "airplane")
                Spacer(minLength: 2)
                Text(L(flight.cabin))
                if !flight.seat.isEmpty { Label(flight.seat, systemImage: "person.fill") }
                Image(systemName: "chevron.right").font(.caption2.bold())
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(18)
        .background(LinearGradient(colors: [airline.tint.opacity(0.105), .clear], startPoint: .topLeading, endPoint: .center))
        .overlay(alignment: .top) { Capsule().fill(airline.stripe).frame(width: 52, height: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).routeDetailPanel(mapGlass)
        .accessibilityElement(children: .combine)
    }
}

struct GroupScreen: View {
    let group: FlightGroup
    @EnvironmentObject private var store: FlightStore

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(group.flights.sorted { $0.date > $1.date }) { flight in
                        if let current = store.flights.first(where: { $0.id == flight.id }) {
                            NavigationLink {
                                DetailScreen(id: current.id, root: false)
                            } label: { FlightTicket(flight: current, catalog: store.catalog) }
                                .buttonStyle(PressStyle())
                        }
                    }
                }.page().padding(.vertical)
            }
            .navigationTitle(group.id).navigationBarTitleDisplayMode(.inline)
            .background(SkyBackground())
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseSheet() } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct DetailScreen: View {
    let id: String
    var root = true
    var mapGlass = false
    var panelScrollEnabled = true
    var preview = false
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @State private var editing = false
    @State private var deleting = false
    @State private var error: String?

    var body: some View {
        Group {
            if let f = store.flights.first(where: { $0.id == id }) {
                ScrollView {
                    VStack(spacing: 16) {
                        boarding(f).liftIn()
                        if preview, store.catalog.airports[f.dep] != nil, store.catalog.airports[f.arr] != nil {
                            RoutePreview(flight: f).id(f.route)
                        }
                        schedule(f).liftIn(1)
                        equipment(f).liftIn(2)
                        if !f.note.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                SectionLabel(label: L("旅途笔记"), symbol: "text.quote")
                                Text(f.note).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(18).routeDetailPanel(mapGlass).liftIn(3)
                        }
                        Button(role: .destructive) { deleting = true } label: {
                            Label(L("删除航段"), systemImage: "trash").frame(minHeight: 44)
                        }.padding(.bottom)
                    }.page().padding(.vertical)
                        .background { if mapGlass { DrawerScrollTop() } }
                }
                .scrollDisabled(!panelScrollEnabled)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { Button(L("编辑")) { editing = true } }
                }
                .sheet(isPresented: $editing) { FlightEditor(existing: f) }
                .confirmationDialog(L("删除 {0} 这段记录？", "\(f.num)"), isPresented: $deleting, titleVisibility: .visible) {
                    Button(L("删除航段"), role: .destructive) {
                        do { try store.remove(f); navigation.sheet = nil } catch { self.error = error.localizedDescription }
                    }
                    Button(L("取消"), role: .cancel) {}
                }
            } else { Text(L("这条记录已被删除")) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if !mapGlass { SkyBackground() } }
        .navigationTitle(L("航班详情")).navigationBarTitleDisplayMode(.inline)
        .toolbar { if root { ToolbarItem(placement: .cancellationAction) { CloseSheet() } } }
        .trouble($error)
    }

    private func boarding(_ f: Flight) -> some View {
        let carrier = store.catalog.carrier(f)
        return VStack(spacing: 22) {
            HStack {
                CarrierMark(code: f.airline, carrier: carrier, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.num).font(.system(.title2, design: .rounded, weight: .bold))
                    Text(carrier.name).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(f.date).font(.subheadline.monospacedDigit())
            }
            Itinerary(flight: f, catalog: store.catalog, animated: true)
            HStack {
                Text(f.distanceKm.formatted() + " km").font(.headline.monospacedDigit())
                Spacer()
                if store.catalog.airports[f.dep] != nil && store.catalog.airports[f.arr] != nil {
                    Button { navigation.locate(f) } label: { Label(L("在地图上查看"), systemImage: "map") }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
        }
        .padding(20)
        .background(LinearGradient(colors: [carrier.tint.opacity(0.18), carrier.second.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).routeDetailPanel(mapGlass)
    }

    private func schedule(_ f: Flight) -> some View {
        let plan = f.timetable(in: store.catalog)
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                SectionLabel(label: L("起降时间"), symbol: "clock")
                Spacer()
                Text(L("机场当地时间")).font(.caption).foregroundStyle(.secondary)
            }
            stop(f, departure: true, day: 0, date: plan.departure)
            Divider()
            stop(f, departure: false, day: plan.offset, date: plan.arrival)
            if let actual = f.actualDurationMin {
                Divider()
                LabeledContent(L("实际飞行时长"), value: Clock.duration(actual)).font(.subheadline.weight(.medium))
            }
        }.padding(18).routeDetailPanel(mapGlass)
    }

    private func stop(_ f: Flight, departure: Bool, day: Int, date: Date?) -> some View {
        let code = departure ? f.dep : f.arr
        let airport = store.catalog.airports[code]
        let terminal = (departure ? f.depTerminal : f.arrTerminal) ?? ""
        let actual = departure ? f.depTimeAct : f.arrTimeAct
        return VStack(alignment: .leading, spacing: 8) {
            Label(airport?.name ?? code, systemImage: departure ? "airplane.departure" : "airplane.arrival")
                .font(.subheadline.bold()).foregroundStyle(Color.sky)
            HStack(spacing: 6) {
                if let airport {
                    Text([airport.displayCountry, airport.tz.label(on: date ?? Date())].filter { !$0.isEmpty }.joined(separator: " · "))
                }
                if !terminal.isEmpty { Text(L("航站楼 {0}", "\(terminal)")) }
            }.font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("计划")).font(.caption)
                Text((departure ? f.depTime : f.arrTime).or("—"))
                if day != 0 { Text((day > 0 ? "+" : "") + L("{0}天", "\(day)")).font(.caption2.bold()).foregroundStyle(Color.late) }
                Spacer(minLength: 0)
                if !actual.isEmpty {
                    Text(L("实际")).font(.caption)
                    Text(actual)
                    if let delay = departure ? f.depDelayMin : f.arrDelayMin { DelayLabel(minutes: delay) }
                }
            }.font(.system(.headline, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
        }
    }

    private func equipment(_ f: Flight) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(label: L("乘机信息"), symbol: "ticket")
            LabeledContent(L("机型"), value: f.aircraft.or("—"))
            LabeledContent(L("注册号"), value: f.reg.or("—"))
            Divider()
            LabeledContent(L("舱位"), value: L(f.cabin))
            LabeledContent(L("座位"), value: f.seat.or("—"))
            if let operating = f.operatingAirline, !operating.isEmpty {
                LabeledContent(L("实际承运航司"), value: store.catalog.carrier(operating).name)
            }
            if let booking = f.bookingClass, !booking.isEmpty { LabeledContent(L("子舱位代码"), value: booking) }
            if let via = f.stopover, !via.isEmpty { LabeledContent(L("经停"), value: via) }
            if let price = f.price { LabeledContent(L("票价"), value: price.formatted()) }
        }.padding(18).routeDetailPanel(mapGlass)
    }
}


// Measure the entire scroll content, not an individual lazily loaded ticket.
private struct DrawerScrollTop: View, PreferenceKey {
    static let defaultValue = true
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value && nextValue() }

    var body: some View {
        GeometryReader { geometry in
            Color.clear.preference(key: Self.self,
                value: geometry.frame(in: .named("mapDrawerViewport")).minY >= -0.5)
        }
    }
}

// Only the map uses this drawer. The log and insights keep their native sheets.
struct MapRouteDrawer: View {
    let item: FlightNavigation.Sheet
    let topBoundary: CGFloat
    var sidebar = false
    let close: () -> Void
    @EnvironmentObject private var store: FlightStore
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.accessibilityReduceTransparency) private var reducedTransparency
    @State private var expanded = false
    @State private var dragY: CGFloat = 0
    @State private var atTop = true
    @State private var pull = DrawerPull()
    @State private var selectedFlight: String?
    @State private var editingFlight: Flight?

    private var flightID: String? {
        if case let .detail(id) = item { return id }
        return selectedFlight
    }

    private var title: String {
        if flightID != nil { return L("航班详情") }
        if case let .group(group) = item { return group.id }
        return L("航线详情")
    }

    var body: some View {
        if sidebar {
            VStack(spacing: 0) {
                header
                entry.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .sheet(item: $editingFlight) { FlightEditor(existing: $0) }
            .accessibilityAction(.escape, close)
        } else {
            drawer
        }
    }

    private var drawer: some View {
        GeometryReader { geometry in
            let bottom = geometry.safeAreaInsets.bottom
            let metrics = MapRouteDrawerMetrics(
                viewport: geometry.size.height + bottom, boundary: topBoundary,
                expanded: expanded, dragY: dragY)
            let width = geometry.size.width
            let compactWidth = min(780, max(1, width - 20))
            let shape = RoundedRectangle(cornerRadius: 32 - 14 * metrics.progress, style: .continuous)
            let drag = drawerDrag(travel: metrics.travel)
            VStack(spacing: 0) {
                // The handle and header can collapse the drawer without stealing vertical scrolling.
                VStack(spacing: 0) {
                    Capsule()
                        .fill(.primary.opacity(0.36))
                        .frame(width: 36, height: 4)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { settle(!expanded) }
                        .accessibilityHidden(true)
                    header
                }
                .contentShape(Rectangle())
                .highPriorityGesture(drag)
                entry
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .coordinateSpace(name: "mapDrawerViewport")
                    .onPreferenceChange(DrawerScrollTop.self) { atTop = $0 }
                    .highPriorityGesture(drag, including: expanded ? .subviews : .all)
                    .simultaneousGesture(pullFromTop(travel: metrics.travel), including: expanded ? .all : .subviews)
            }
            .padding(.bottom, bottom)
            .frame(width: compactWidth + (width - compactWidth) * metrics.progress, height: metrics.height, alignment: .top)
            .clipShape(shape)
            .background {
                // Limit touch capture to the card itself. The uncovered map remains interactive.
                Color.clear.contentShape(shape).onTapGesture {}
                    .accessibilityHidden(true)
            }
            .mapRouteDrawerGlass(shape, progress: metrics.progress, opaque: reducedTransparency)
            .overlay { shape.strokeBorder(.primary.opacity(0.09 - 0.035 * metrics.progress), lineWidth: 0.75).allowsHitTesting(false) }
            .accessibilityAction(named: Text(expanded ? L("收起详情") : L("展开为全屏"))) { settle(!expanded) }
            .accessibilityAction(.escape, close)
            .position(x: width / 2, y: metrics.top + metrics.availableHeight - metrics.height / 2)
        }
        .sheet(item: $editingFlight) { FlightEditor(existing: $0) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if selectedFlight != nil {
                Button { selectedFlight = nil } label: {
                    Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("返回航线"))
            } else {
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("关闭详情"))
            }
            Text(title).font(.headline).lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            if let flightID, let flight = store.flights.first(where: { $0.id == flightID }) {
                Button(L("编辑")) { editingFlight = flight }
                    .padding(.horizontal, 9).frame(minHeight: 44)
            } else if sidebar {
                Color.clear.frame(width: 44, height: 44)
            } else {
                Button { settle(!expanded) } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.up").frame(width: 44, height: 44)
                }
                .accessibilityLabel(expanded ? L("收起详情") : L("展开为全屏"))
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 8)
    }

    @ViewBuilder private var entry: some View {
        if let flightID {
            DetailScreen(id: flightID, root: false, mapGlass: true, panelScrollEnabled: sidebar || expanded)
                .id(flightID)
        } else if case let .group(group) = item {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(group.flights.sorted { $0.date > $1.date }) { flight in
                        if let current = store.flights.first(where: { $0.id == flight.id }) {
                            Button {
                                selectedFlight = current.id
                            } label: {
                                FlightTicket(flight: current, catalog: store.catalog, mapGlass: true)
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                }.page().padding(.vertical, 12)
                    .background { DrawerScrollTop() }
            }
            .scrollDisabled(!sidebar && !expanded)
        }
    }

    private func pullFromTop(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 9, coordinateSpace: .global)
            .onChanged { value in
                guard expanded else { return }
                pull.update(value.translation, atTop: atTop)
                dragY = min(travel, pull.distance)
            }
            .onEnded { value in
                defer { pull = DrawerPull() }
                guard expanded, dragY > 0 else { return }
                settle(!atTop || !pull.shouldCollapse(predictedY: value.predictedEndTranslation.height))
            }
    }

    private func drawerDrag(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 9, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.height) >= abs(value.translation.width) else { return }
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { dragY = value.translation.height }
            }
            .onEnded { value in
                guard abs(value.translation.height) >= abs(value.translation.width) else {
                    settle(expanded)
                    return
                }
                let actual = dragY
                let predicted = value.predictedEndTranslation.height
                if !expanded && (actual > 89 || (actual > 35 && predicted > 150)) {
                    close()
                } else {
                    let projected = (expanded ? travel : 0) - predicted
                    settle(projected > travel / 2)
                }
            }
    }

    private func settle(_ isExpanded: Bool) {
        withAnimation(.easeOut(duration: reducedMotion ? 0.14 : 0.26)) {
            expanded = isExpanded
            dragY = 0
        }
    }
}


private struct DrawerPull {
    private var consumed: CGFloat = 0
    private(set) var distance: CGFloat = 0

    mutating func update(_ translation: CGSize, atTop: Bool) {
        let y = translation.height
        // Only count the part of this swipe after the content reached the top.
        if !atTop || abs(translation.width) > abs(y) {
            consumed = y
        }
        consumed = min(consumed, y)
        distance = y - consumed
    }

    func shouldCollapse(predictedY: CGFloat) -> Bool {
        distance >= 64 || (distance >= 24 && predictedY - consumed >= 120)
    }
}

private struct MapRouteDrawerMetrics {
    let top: CGFloat
    let availableHeight: CGFloat
    let travel: CGFloat
    let height: CGFloat
    let progress: CGFloat

    init(viewport: CGFloat, boundary: CGFloat, expanded: Bool, dragY: CGFloat) {
        top = min(max(0, boundary), max(0, viewport - 1))
        availableHeight = max(1, viewport - top)
        let collapsed = min(470, max(155, availableHeight * 0.53), availableHeight * 0.8)
        travel = max(1, availableHeight - collapsed)
        let rest = expanded ? availableHeight : collapsed
        height = min(availableHeight, max(collapsed - min(92, collapsed * 0.25), rest - dragY))
        progress = min(1, max(0, (height - collapsed) / travel))
    }
}

struct FlightSidebar: View {
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @Binding var query: FlightQuery
    let results: [Flight]
    let selected: String?
    var onMap = false
    let select: (Flight) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("飞行日志")).font(.title3.bold())
                Spacer()
                Text(L("{0} 段航程", "\(results.count)")).font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight: 44).padding(.leading, onMap ? 44 : 4)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("航班、城市、机场、机型或机号"), text: $query.search)
                    .font(.subheadline).autocorrectionDisabled()
                if !query.search.isEmpty {
                    Button { query.search = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 32, height: 44)
                    }.accessibilityLabel(L("清除搜索"))
                }
            }.padding(.horizontal, 12).frame(height: 44).card(20)
            FlightFilters(query: $query)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if results.isEmpty {
                            Text(store.flights.isEmpty ? L("还没有飞行记录") : L("没有匹配的航班"))
                                .foregroundStyle(.secondary).padding(.top, 24)
                            if store.flights.isEmpty {
                                Button(L("记录航班")) { navigation.sheet = .newFlight }
                            } else {
                                Button(L("清除筛选")) {
                                    query = FlightQuery()
                                    if onMap { navigation.hidden.removeAll() }
                                }
                            }
                        }
                        ForEach(results) { flight in
                            row(flight).id(flight.id)
                        }
                    }.padding(2)
                }
                .scrollDismissesKeyboard(.interactively)
                .onAppear { if let selected { reader.scrollTo(selected, anchor: .center) } }
                .onChange(of: selected) { id in
                    if onMap, let id { reader.scrollTo(id, anchor: .center) }
                }
                .onChange(of: query) { _ in
                    if let first = results.first { reader.scrollTo(first.id, anchor: .top) }
                }
            }
        }.padding(12).card(28)
    }

    private func row(_ flight: Flight) -> some View {
        let active = selected == flight.id
        return HStack(spacing: 0) {
            Button { select(flight) } label: {
                HStack(spacing: 9) {
                    CarrierMark(code: flight.airline, carrier: store.catalog.carrier(flight))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(flight.dep + " → " + flight.arr).font(.headline)
                        Text(flight.num + " · " + flight.date).font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1).minimumScaleFactor(0.72)
                    Spacer(minLength: 0)
                }.padding(.leading, 10).frame(minHeight: 66).contentShape(Rectangle())
            }.accessibilityAddTraits(active ? .isSelected : [])
            if onMap {
                Button {
                    select(flight)
                    navigation.sheet = .detail(flight.id)
                } label: {
                    Image(systemName: "info.circle").frame(width: 44, height: 52)
                }.accessibilityLabel(L("航班详情"))
            }
        }
        .buttonStyle(.plain)
        .background(Color.sky.opacity(active ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 18))
        .card(18)
        .overlay { if active { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.sky, lineWidth: 2) } }
        .contextMenu {
            Button(L("在地图上查看")) { navigation.locate(flight) }
                .disabled(store.catalog.airports[flight.dep] == nil || store.catalog.airports[flight.arr] == nil)
        }
    }
}

private struct RoutePreview: View {
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    let flight: Flight
    @State private var viewport = MapViewport()
    @State private var unavailable = false

    private var book: FlightBook {
        var result = FlightBook()
        result.flights = [flight]
        return result
    }

    var body: some View {
        if !unavailable {
            Button { navigation.locate(flight) } label: {
                FlightGlobe(viewport: viewport, book: book, catalog: store.catalog, hidden: [],
                            focus: nil, reduced: true, onSelect: { _, _ in },
                            onFailure: { unavailable = true })
                    .allowsHitTesting(false).frame(height: 230)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .frame(width: 40, height: 40).glass().padding(12)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24))
            }.buttonStyle(.plain).accessibilityLabel(L("在地图上查看"))
        }
    }
}
