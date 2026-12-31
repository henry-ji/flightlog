import SwiftUI

func T(_ chinese: String, _ english: String) -> String {
    Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? chinese : english
}

#if os(macOS)
struct Frost: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorSchemeContrast) var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if opaque || contrast == .increased {
                content.background(Color(nsColor: .windowBackgroundColor), in: shape).overlay(
                    shape.stroke(.secondary))
            } else if #available(macOS 26, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                content.background(.regularMaterial, in: shape).overlay(shape.stroke(.white.opacity(0.22)))
            }
        }
    }
}
extension View {
    func panel(_ radius: CGFloat = 18) -> some View { modifier(Frost(radius: radius)) }
}

private struct InsightsKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    fileprivate var insights: Binding<Bool>? {
        get { self[InsightsKey.self] }
        set { self[InsightsKey.self] = newValue }
    }
}

private struct MapStylePicker: View {
    @AppStorage("mapStyle") private var style = 0
    var body: some View {
        Picker(T("底图", "Basemap"), selection: $style) {
            Text(T("地球", "Globe")).tag(0)
            Text(T("街道", "Street")).tag(1)
            Text(T("卫星", "Satellite")).tag(2)
        }
    }
}

private struct InsightsCommands: Commands {
    @FocusedBinding(\.insights) private var insights

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Menu(T("底图", "Basemap")) { MapStylePicker().pickerStyle(.inline) }
                .disabled(insights != false)
            Button(insights == true ? T("返回地图", "Back to map") : T("飞行统计", "Flight insights")) {
                insights?.toggle()
            }.keyboardShortcut("i").disabled(insights == nil)
        }
    }
}

@main struct NativeLog: App {
    @StateObject private var store: FlightStore
    @Environment(\.scenePhase) var phase
    init() {
        NSWindow.allowsAutomaticWindowTabbing = false
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let override = ProcessInfo.processInfo.environment["FLIGHTLOG_DATA_DIR"]
        let folder =
            override.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? support.appendingPathComponent("FlightLog Native")
        let disk = FlightDisk(folder: folder)
        let file = folder.appendingPathComponent("flightlog.json")
        var failure: String?
        if override == nil, !fm.fileExists(atPath: file.path) {
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let sources = [
                docs.appendingPathComponent("FlightLog/data"), support.appendingPathComponent("flightlog/data"),
                support.appendingPathComponent("航迹/data"),
            ]
            if let source = sources.map({ $0.appendingPathComponent("flightlog.json") }).first(where: {
                fm.fileExists(atPath: $0.path)
            }) {
                do {
                    let data = try Data(contentsOf: source)
                    try JSONDecoder().decode(FlightBook.self, from: data).validate()
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    try data.write(to: file, options: .withoutOverwriting)
                } catch { failure = error.localizedDescription }
            }
        }
        let model = FlightStore(disk: disk)
        if let failure { model.show(failure) }
        _store = StateObject(wrappedValue: model)
    }
    var body: some Scene {
        Window(T("航迹", "FlightLog"), id: "flightlog") {
            Workspace().environmentObject(store).frame(minWidth: 920, minHeight: 580)
                .onAppear { store.foreground(true) }
        }.defaultSize(width: 1320, height: 840)
            .onChange(of: phase) { store.foreground(phase != .background) }
            .commands { InsightsCommands() }
        Settings { Preferences().environmentObject(store) }
    }
}

#else
extension View {
    func panel(_ radius: CGFloat = 18) -> some View { modifier(TabletGlass(radius: radius)) }
}
#endif

struct Workspace: View {
    @EnvironmentObject var store: FlightStore
    @State var query = FlightQuery()
    @State var selected: Flight?
    @State var airport: String?
    @State var launch: CFTimeInterval?
    @State var wholeRoute = true
    @State var editor: Flight?
    @State var stats = false
    @State private var collapsed = false
    @FocusState private var searching: Bool
    #if os(iOS)
    let panelWidth: CGFloat
    @EnvironmentObject private var navigation: FlightNavigation
    @State private var settings = false
    @State private var detail: Flight?
    #else
    private let panelWidth: CGFloat = 336
    #endif
    @AppStorage("mapStyle") var style = 0
    @AppStorage("theme") var theme = 0

    func choose(_ flight: Flight?, _ code: String? = nil, all: Bool = true) {
        wholeRoute = all
        selected = flight
        airport = code
        launch = flight == nil ? nil : CACurrentMediaTime()
        if flight != nil || code != nil { collapsed = false }
    }

    private func section(_ insights: Bool) -> some View {
        Button {
            stats = insights
        } label: {
            Label(
                insights ? T("飞行统计", "Insights") : T("航线地图", "Map"),
                systemImage: insights ? "chart.bar.fill" : "map.fill"
            )
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(stats == insights ? Color.white : Color.primary)
            .background {
                if stats == insights { Capsule().fill(Color(red: 0.05, green: 0.36, blue: 0.83).gradient) }
            }
            .contentShape(Capsule())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(stats == insights ? .isSelected : [])
    }

    func sidebar(_ shown: [Flight], height: CGFloat) -> some View {
        FlightPanel(collapsed: $collapsed, height: height) {
            HStack(spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField(T("搜索航班、机场、机型", "Search flights, airports, aircraft"), text: $query.search)
                        .textFieldStyle(.plain).focused($searching)
                    if !query.search.isEmpty {
                        Button {
                            query.search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 13).frame(height: 36)
                    .background(.primary.opacity(0.065), in: Capsule())
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.13), lineWidth: 0.7))
                Button {
                    editor = Flight()
                } label: {
                    Image(systemName: "plus").font(.title3.bold()).frame(width: 36, height: 36)
                        .background(.blue.opacity(0.14), in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor).help(L("记录航班"))
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    section(false)
                    section(true)
                }
                .padding(3).background(.primary.opacity(0.055), in: Capsule())
                .padding(.horizontal, 14).padding(.top, 16)
                HStack {
                    Text(airport ?? selected?.route ?? T("所有航班", "All flights")).font(.headline)
                    Text("\(shown.count)").foregroundStyle(.secondary)
                    Spacer()
                    if airport != nil || selected != nil {
                        Button {
                            choose(nil)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain)
                    }
                    Menu {
                        Picker(T("排序", "Sort"), selection: $query.sort) {
                            ForEach(FlightSort.allCases) { Text(L($0.rawValue)).tag($0) }
                        }
                        Picker(T("年份", "Year"), selection: $query.year) {
                            Text(T("全部年份", "All years")).tag("")
                            ForEach(Set(store.flights.map(\.year)).sorted(by: >), id: \.self) { Text($0).tag($0) }
                        }
                        Picker(T("航司", "Airline"), selection: $query.airline) {
                            Text(T("全部航司", "All airlines")).tag("")
                            ForEach(Set(store.flights.map(\.airline)).sorted(), id: \.self) {
                                Text(store.catalog.carrier($0).name).tag($0)
                            }
                        }
                    } label: {
                        Image(
                            systemName: query.year + query.airline == ""
                                ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton).fixedSize()
                    #else
                    .font(.title3).frame(width: 44, height: 44)
                    #endif
                }.padding(.horizontal, 18)
                #if os(macOS)
                .padding(.vertical, 12)
                #endif
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(shown) { f in
                                Button {
                                    stats = false
                                    choose(f, all: false)
                                } label: {
                                    Pass(f: f, catalog: store.catalog, active: selected?.id == f.id)
                                }.buttonStyle(.plain).id(f.id)
                                    .contextMenu {
                                        #if os(iOS)
                                        Button(L("航班详情")) { detail = f }
                                        #endif
                                        Button(L("编辑")) { editor = f }
                                    }
                            }
                        }.padding(.horizontal, 12).padding(.vertical, 5)
                    }.onChange(of: selected?.id) { if let selected { proxy.scrollTo(selected.id, anchor: .top) } }
                        .overlay {
                            if shown.isEmpty {
                                ContentUnavailableView(
                                    store.loadError ?? T("暂无航班", "No flights"), systemImage: "airplane",
                                    description: Text(T("添加航班或调整筛选条件", "Add a flight or change the filters")))
                            }
                        }
                }
            }
        }.frame(width: panelWidth)
            .onChange(of: searching) { if searching { collapsed = false } }
            .onChange(of: collapsed) { if collapsed { searching = false } }
    }

    var body: some View {
        let results = query.results(store.flights, in: store.catalog)
        let shown = results.filter { f in
            if let airport { return f.dep == airport || f.arr == airport }
            return selected == nil || f.route == selected?.route
        }
        let tracks = Track.make(results, store.catalog)
        let lights = selected.flatMap { f -> RouteLights? in
            guard let track = tracks.first(where: { $0.flight.route == f.route }) else { return nil }
            return wholeRoute ? track.lights : RouteLights(reverse: [f.dep != track.flight.dep])
        }
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                if stats {
                    Summary(
                        data: Insights(shown, in: store.catalog, monthly: !query.year.isEmpty),
                        catalog: store.catalog, year: $query.year,
                        years: Set(store.flights.map(\.year)).sorted(by: >)
                    ) { flight in
                        stats = false
                        choose(flight, all: false)
                    }
                    .padding(.leading, collapsed ? 0 : panelWidth + 12)
                    .padding(.bottom, collapsed ? 80 : 0)
                } else {
                    Atlas(
                        tracks: tracks, selected: selected, launch: launch, lights: lights,
                        select: { choose($0, $1) },
                        style: $style, sidebarWidth: panelWidth + 16
                    )
                    .overlay(alignment: .bottom) {
                        if let f = selected {
                            #if os(iOS)
                            TabletFlightActions(flight: f, inspect: { detail = f }, replay: { choose(f) },
                                                edit: { editor = f }, close: { choose(nil) })
                                .padding(.leading, panelWidth + 20).padding(.trailing, 76).padding(.bottom, 36)
                            #else
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("\(f.num)   \(f.dep) → \(f.arr)").font(.headline)
                                    Text("\(f.date)   \(f.reg)  \(f.aircraft)").foregroundStyle(.secondary)
                                }
                                Button {
                                    choose(f)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                }.help(T("重播整条航线", "Replay all flights on this route"))
                                Button {
                                    editor = f
                                } label: {
                                    Image(systemName: "pencil")
                                }.help(L("编辑"))
                                Button {
                                    choose(nil)
                                } label: {
                                    Image(systemName: "xmark")
                                }
                            }.buttonStyle(.borderless).padding(16).panel(24).padding(.bottom, 20).padding(
                                .leading, panelWidth + 16)
                            #endif
                        }
                    }
                }
                sidebar(shown, height: max(68, geo.size.height - 16)).padding(8)
            }.frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
                #if os(iOS)
                .overlay(alignment: .topTrailing) {
                    if !stats {
                        TabletMapTools(style: $style, settings: $settings)
                            .padding(.leading, panelWidth + 24).padding(.trailing, 12).padding(.top, 8)
                    }
                }
                #else
                .navigationTitle(T("航迹", "FlightLog"))
                .toolbar {
                    if !stats {
                        ToolbarItem(placement: .primaryAction) {
                            MapStylePicker().pickerStyle(.segmented).fixedSize()
                        }
                    } else {
                        ToolbarItem(placement: .primaryAction) {
                            Button { stats = false } label: {
                                Label(T("返回地图", "Back to map"), systemImage: "map")
                            }
                        }
                    }
                    ToolbarItem { SettingsLink { Label(T("设置", "Settings"), systemImage: "gearshape") } }
                }
                #endif
        }
        #if os(macOS)
        .preferredColorScheme(theme == 0 ? nil : theme == 1 ? .light : .dark)
        #endif
        .onChange(of: query) { choose(nil) }
        .onChange(of: store.flights) {
            if let f = selected { selected = store.flights.first { $0.id == f.id } }
            if selected == nil { launch = nil }
        }
        #if os(iOS)
        .sheet(item: $editor) { flight in
            FlightEditor(existing: store.flights.first { $0.id == flight.id })
        }
        .sheet(isPresented: $settings) { SettingsScreen() }
        .sheet(item: $detail) { flight in
            NavigationStack { DetailScreen(id: flight.id) }
        }
        .onChange(of: store.flights) {
            if let detail, !store.flights.contains(where: { $0.id == detail.id }) { self.detail = nil }
        }
        .onChange(of: navigation.focus, initial: true) { _, focus in
            guard let focus else { return }
            detail = nil
            stats = false
            choose(focus.flight, all: focus.wholeRoute)
        }
        .onAppear {
            navigation.tab = .map
            navigation.sheet = nil
        }
        #else
        .onExitCommand { if stats { stats = false } else { choose(nil) } }
        .sheet(item: $editor) { Editor(draft: $0) }
        .focusedSceneValue(\.insights, $stats)
        #endif
        .overlay(alignment: .top) {
            if let notice = store.notice {
                HStack {
                    Text(notice.title)
                    if let f = notice.undo { Button(L("撤销")) { store.undo(f) } }
                }.padding().panel().padding()
            }
        }
    }
}

struct Pass: View {
    let f: Flight
    let catalog: Catalog
    let active: Bool
    func end(_ code: String, _ time: String) -> some View {
        VStack(alignment: code == f.dep ? .leading : .trailing, spacing: 2) {
            Text(code).font(.system(size: 26, weight: .bold, design: .rounded))
            Text(catalog.airports[code]?.place ?? code).font(.caption).foregroundStyle(.secondary)
            Text(time).font(.headline.monospacedDigit())
        }
    }
    var body: some View {
        let airline = catalog.carrier(f)
        let color = Color(carrier: airline.color)
        VStack(spacing: 10) {
            HStack {
                #if os(iOS)
                CarrierMark(code: f.airline, carrier: airline, size: 22)
                #else
                if let url = Bundle.main.url(
                    forResource: f.airline, withExtension: "png", subdirectory: "airlines"),
                    let logo = NSImage(contentsOf: url)
                {
                    Image(nsImage: logo).resizable().scaledToFit().frame(width: 20, height: 20)
                }
                #endif
                Text(f.num).bold()
                Text(airline.short).foregroundStyle(.secondary)
                Spacer()
                Text(f.date).font(.caption.monospacedDigit())
            }
            HStack {
                end(f.dep, f.depTime)
                Spacer(minLength: 5)
                VStack(spacing: 6) {
                    Text(Clock.duration(f.durationMin))
                    HStack(spacing: 2) {
                        ForEach(0..<2) { i in
                            if i == 1 { Image(systemName: "airplane") }
                            Rectangle().frame(height: 1).opacity(0.55)
                        }
                    }.foregroundStyle(color)
                    Text("\(f.distanceKm) km")
                }.font(.caption).frame(maxWidth: 96)
                Spacer(minLength: 5)
                end(f.arr, f.arrTime)
            }
            Path { p in
                p.move(to: .zero)
                p.addLine(to: CGPoint(x: 600, y: 0))
            }
            .stroke(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4])).frame(height: 1)
            .clipped()
            HStack {
                if let delay = f.arrDelayMin {
                    Text(Clock.delay(delay)).foregroundStyle(delay > 0 ? Color.orange : Color.green)
                }
                Text(f.reg)
                Text(f.aircraft)
                Spacer()
                Text(L(f.cabin))
                Text(f.seat).bold()
            }.font(.caption)
        }
        .lineLimit(1).minimumScaleFactor(0.8).padding(15)
        .overlay(alignment: .top) { Capsule().fill(color).frame(width: 72, height: 3) }
        .panel().overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.accentColor, lineWidth: active ? 2 : 0))
        .contentShape(Rectangle())
    }
}
