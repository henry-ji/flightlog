import SwiftUI

@main
struct FlightLogApp: App {
    @StateObject private var store = FlightStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("flightlog.appearance") private var appearance = "auto"

    var body: some Scene {
        WindowGroup {
            Group {
                if let failure = store.loadError { RecoveryScreen(failure: failure) }
                else { FlightHome() }
            }
            .tint(.sky)
            .preferredColorScheme(appearance == "auto" ? nil : appearance == "dark" ? .dark : .light)
            .environmentObject(store)
            .onAppear { store.foreground(phase == .active) }
            .onChange(of: phase) { value in store.foreground(value == .active) }
        }
    }
}

@MainActor
final class FlightNavigation: ObservableObject {
    enum Tab { case map, log, insights }
    enum Sheet: Identifiable {
        case newFlight, settings, detail(String), group(FlightGroup)
        var id: String {
            switch self {
            case .newFlight: return "new"
            case .settings: return "settings"
            case .detail(let id): return "flight/" + id
            case .group(let group): return "group/" + group.id
            }
        }
    }

    struct Focus: Equatable {
        let flight: Flight
        var wholeRoute = false
        let launch = Date()
        let request = UUID()

        func lights(for flights: [Flight]) -> RouteLights {
            let ordered = wholeRoute ? flights.sorted { ($0.date, $0.depTime, $0.id) < ($1.date, $1.depTime, $1.id) } : [flight]
            return RouteLights(reverse: ordered.map { $0.dep != flight.dep })
        }
    }

    @Published var tab = Tab.map {
        willSet {
            // Clear the drawer before the destination tab can present it as a sheet.
            if newValue != .map, mapRoute != nil { sheet = nil }
        }
    }
    @Published var sheet: Sheet? {
        didSet { if sheet == nil && focus?.wholeRoute == true { focus = nil } }
    }
    @Published var hidden: Set<String> = []
    @Published var focus: Focus?

    var mapRoute: Sheet? {
        guard tab == .map, let item = sheet else { return nil }
        switch item {
        case .detail, .group: return item
        case .newFlight, .settings: return nil
        }
    }

    func locate(_ flight: Flight) {
        hidden.remove(flight.airline)
        focus = Focus(flight: flight)
        sheet = nil
        tab = .map
    }

    func selectMapItem(_ flights: [Flight], title: String) {
        guard !flights.isEmpty else { focus = nil; sheet = nil; return }
        focus = flights.first.flatMap { $0.route == title ? Focus(flight: $0, wholeRoute: true) : nil }
        open(flights, title: title)
    }

    func open(_ flights: [Flight], title: String) {
        if flights.count == 1, let only = flights.first { sheet = .detail(only.id) }
        else if !flights.isEmpty { sheet = .group(FlightGroup(title, flights: flights)) }
    }
}

struct FlightHome: View {
    @EnvironmentObject private var store: FlightStore
    @StateObject private var navigation = FlightNavigation()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.colorScheme) private var scheme
    @AppStorage("map.style") private var theme = MapTheme.globe

    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var typeSize


    private var nativeSheet: Binding<FlightNavigation.Sheet?> {
        Binding(
            get: { navigation.mapRoute == nil ? navigation.sheet : nil },
            set: { newValue in
                if newValue != nil || navigation.mapRoute == nil { navigation.sheet = newValue }
            }
        )
    }

    var body: some View {
        Group {
            if width == .regular && height != .compact && !typeSize.isAccessibilitySize {
                GeometryReader { proxy in
                    let layout = FlightWorkspace(width: proxy.size.width, regular: true)
                    if layout.wide {
                        Workspace(panelWidth: layout.sidebar)
                            .environmentObject(navigation)
                    } else { phone }
                }
            } else { phone }
        }
    }

    private var phone: some View {
        TabView(selection: $navigation.tab) {
            FlightMapScreen()
                .environment(\.horizontalSizeClass, width)
                .tabItem { Label(L("地图"), systemImage: "map.fill") }.tag(FlightNavigation.Tab.map)
            LogScreen()
                .environment(\.horizontalSizeClass, width)
                .tabItem { Label(L("日志"), systemImage: "book.closed.fill") }.tag(FlightNavigation.Tab.log)
            InsightsScreen()
                .environment(\.horizontalSizeClass, width)
                .tabItem { Label(L("总结"), systemImage: "chart.bar.fill") }.tag(FlightNavigation.Tab.insights)
        }
        // Keep tabs on the bottom on iPad, without changing the page's own size class.
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.colorScheme, navigation.tab == .map && theme != .streets && theme != .globe ? .dark : scheme)
        .overlay(alignment: .top) {
            if let notice = store.notice, navigation.sheet == nil {
                HStack(spacing: 12) {
                    Image(systemName: notice.undo == nil ? "checkmark.circle.fill" : "trash")
                    Text(notice.title).font(.subheadline.weight(.medium))
                    if let undo = notice.undo {
                        Button(L("撤销")) { store.undo(undo) }.font(.subheadline.bold())
                    }
                    Button { store.notice = nil } label: { Image(systemName: "xmark").font(.caption.bold()) }
                        .accessibilityLabel(L("关闭提示"))
                }.padding(14).glass().padding(12)
                    .transition(reduced ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .id(notice.id)
            }
        }
        .animation(reduced ? nil : .spring(response: 0.38, dampingFraction: 0.78), value: store.notice?.id)
        .sheet(item: nativeSheet) { item in
            switch item {
            case .newFlight: FlightEditor()
            case .settings: SettingsScreen()
            case .detail(let id): NavigationStack { DetailScreen(id: id) }
            case .group(let group): GroupScreen(group: group)
            }
        }
        .environmentObject(navigation)
        .onChange(of: store.stats.airlines.map(\.id)) { labels in
            navigation.hidden.formIntersection(labels)
        }
    }
}

struct PageActions: ToolbarContent {
    @EnvironmentObject private var navigation: FlightNavigation
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            Button { navigation.sheet = .newFlight } label: { Label(L("记录航班"), systemImage: "plus") }
            Button { navigation.sheet = .settings } label: { Label(L("设置"), systemImage: "gearshape") }
        }
    }
}

struct RecoveryScreen: View {
    @EnvironmentObject private var store: FlightStore
    let failure: String
    @State private var selected: URL?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(L("原文件仍保留在本机"), systemImage: "externaldrive.badge.exclamationmark")
                    Text(failure).foregroundStyle(.secondary)
                    Button(L("重新读取")) { store.load() }
                }
                Section(L("恢复航班备份")) {
                    ForEach(store.disk.snapshots(), id: \.self) { url in
                        Button(String(url.lastPathComponent.prefix(19))) { selected = url }
                    }
                }
            }
            .navigationTitle(L("读取数据失败"))
            .alert(L("用此备份恢复航班？"), isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { url in
                Button(L("恢复"), role: .destructive) {
                    do { try store.recover(url) } catch { self.error = error.localizedDescription }
                }
                Button(L("取消"), role: .cancel) {}
            } message: { _ in Text(L("将保留当前文件的副本。")) }
            .trouble($error)
        }
    }
}
