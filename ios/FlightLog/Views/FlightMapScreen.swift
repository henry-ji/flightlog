import SwiftUI
import MapKit

enum MapTheme: String, CaseIterable, Identifiable {
    case globe = "航迹地球 · 离线", dark = "暗色航图", satellite = "卫星影像", streets = "街道地图"
    var id: Self { self }
    var icon: String {
        switch self {
        case .globe: return "globe.asia.australia.fill"
        case .dark: return "moon.stars"
        case .satellite: return "globe.asia.australia"
        case .streets: return "map"
        }
    }
}

// Read the live camera before SwiftUI replaces the outgoing renderer.
@MainActor final class MapViewport {
    weak var globe: GlobeView?
    weak var map: MKMapView?
    private(set) var camera: GlobeCamera?
    private(set) var rect: MKMapRect?
    private var mapSize = CGSize.zero

    // Sample the actual screen center and local scale, including MapKit's camera insets.
    static func screenRect(_ map: MKMapView) -> MKMapRect? {
        let bounds = map.bounds
        let mid = CGPoint(x: bounds.midX, y: bounds.midY)
        let center = MKMapPoint(map.convert(mid, toCoordinateFrom: map))
        let delta = min(32, bounds.width / 4)
        guard delta > 0, bounds.height > 0 else { return nil }
        let east = MKMapPoint(map.convert(CGPoint(x: mid.x + delta, y: mid.y), toCoordinateFrom: map))
        let units = (east.x - center.x).remainder(dividingBy: MKMapSize.world.width) / delta
        guard units.isFinite, units > 0, center.y.isFinite else { return nil }
        let width = bounds.width * units, height = bounds.height * units
        return MKMapRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    static func restore(_ target: MKMapRect, on map: MKMapView) {
        map.setVisibleMapRect(target, edgePadding: .zero, animated: false)
        guard let actual = screenRect(map) else { return }
        let factor = target.width / actual.width
        let dx = (target.midX - actual.midX).remainder(dividingBy: MKMapSize.world.width)
        let dy = target.midY - actual.midY
        let tolerance = actual.width / map.bounds.width * 0.5
        guard abs(dx) > tolerance || abs(dy) > tolerance || abs(target.width - actual.width) > tolerance else { return }
        let width = target.width * factor, height = target.height * factor
        let adjusted = MKMapRect(x: target.midX + dx * factor - width / 2,
                                 y: target.midY + dy * factor - height / 2,
                                 width: width, height: height)
        map.setVisibleMapRect(adjusted, edgePadding: .zero, animated: false)
    }

    func capture(from theme: MapTheme) {
        if theme == .globe {
            guard let globe, globe.bounds.width > 0, globe.bounds.height > 0 else { return }
            let current = globe.camera
            // Keep the exact MapKit zoom on a round trip beyond the globe's zoom limits.
            if let camera, camera.longitude == current.longitude, camera.latitude == current.latitude,
               camera.zoom == current.zoom, mapSize == globe.bounds.size { return }
            camera = current
            mapSize = globe.bounds.size
            let lat = min(85.05112878, max(-85.05112878, current.latitude))
            let center = MKMapPoint(CLLocationCoordinate2D(
                latitude: lat, longitude: current.longitude.remainder(dividingBy: 360)))
            let units = GlobeCamera.mapUnitsPerPoint(latitude: lat,
                radius: GlobeCamera.phoneRadius(mapSize) * current.zoom, world: MKMapSize.world.width)
            rect = MKMapRect(x: center.x - mapSize.width * units / 2,
                             y: center.y - mapSize.height * units / 2,
                             width: mapSize.width * units, height: mapSize.height * units)
        } else {
            guard let map, let visible = Self.screenRect(map) else { return }
            mapSize = map.bounds.size
            rect = visible
            let world = MKMapSize.world.width
            let x = visible.midX - floor(visible.midX / world) * world
            let center = MKMapPoint(x: x, y: visible.midY).coordinate
            let scale = GlobeCamera.mapUnitsPerPoint(latitude: center.latitude,
                radius: GlobeCamera.phoneRadius(mapSize), world: world)
            camera = GlobeCamera(longitude: center.longitude, latitude: center.latitude,
                                 zoom: min(110, max(0.72, scale * mapSize.width / visible.width)))
        }
    }
}

struct FlightMapScreen: View {
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.colorScheme) private var scheme
    @AppStorage("map.style") private var theme = MapTheme.globe
    @State private var viewport = MapViewport()
    @State private var expanded = false
    @State private var topBarBottom: CGFloat = 0
    private static let layoutSpace = "flightlog-map-layout"

    @Environment(\.flightWorkspace) private var layout
    @State private var collapsed = false
    @State private var query = FlightQuery()

    private var showsSidebar: Bool { layout.wide && !collapsed }

    @ViewBuilder private var atlas: some View {
        if theme == .globe {
            FlightGlobe(viewport: viewport, book: store.book, catalog: store.catalog, hidden: navigation.hidden, focus: navigation.focus,
                        reduced: reduced, onSelect: { navigation.selectMapItem($0, title: $1) },
                        onFailure: { theme = .dark })
        } else {
            RouteMap(viewport: viewport, book: store.book, catalog: store.catalog, theme: theme,
                     hidden: navigation.hidden, focus: navigation.focus,
                     reduced: reduced, onSelect: { navigation.selectMapItem($0, title: $1) })
        }
    }

    @ViewBuilder private var mapCanvas: some View {
        if #available(iOS 26.0, *), layout.wide {
            atlas.backgroundExtensionEffect()
                .safeAreaInset(edge: .leading, spacing: 0) {
                    Color.clear.frame(width: showsSidebar ? layout.sidebar + 24 : 0)
                        .allowsHitTesting(false)
                }
                .ignoresSafeArea()
        } else {
            atlas.ignoresSafeArea().padding(.leading, showsSidebar ? layout.sidebar + 24 : 0)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            if let item = navigation.mapRoute {
                MapRouteDrawer(item: item, topBoundary: 0, sidebar: true) { navigation.sheet = nil }
                    .id(item.id).padding(.vertical, 6).card(28)
            } else {
                let visible = store.flights.filter { !navigation.hidden.contains($0.airline) }
                FlightSidebar(query: $query, results: query.results(visible, in: store.catalog),
                              selected: navigation.focus?.flight.id, onMap: true) { flight in
                    navigation.locate(flight)
                }
            }
        }
        .frame(width: layout.sidebar)
        .padding(12)
    }

    private var sidebarButton: some View {
        Button {
            withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { collapsed.toggle() }
        } label: {
            Image(systemName: "sidebar.left").font(.headline).frame(width: 44, height: 44).glass()
        }
        .accessibilityLabel(collapsed ? L("显示侧栏") : L("隐藏侧栏"))
    }

    var body: some View {
        let routeVisible = navigation.mapRoute != nil && !layout.wide
        ZStack {
            if layout.wide { SkyBackground() }
            mapCanvas
            VStack(spacing: 10) {
                topBar
                    .padding(.leading, layout.wide && collapsed ? 52 : 0)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(key: MapTopBarBottom.self,
                                value: geometry.frame(in: .named(Self.layoutSpace)).maxY)
                        }.allowsHitTesting(false)
                    }
                Spacer(minLength: 0)
                if store.flights.isEmpty && height != .compact {
                    Button { navigation.sheet = .newFlight } label: {
                        Label(L("记录第一段航程"), systemImage: "airplane.departure")
                            .font(.headline).padding(.horizontal, 20).frame(height: 48).glass()
                    }.buttonStyle(PressStyle()).liftIn()
                }
                if expanded && !routeVisible {
                    filters
                        .transition(reduced ? .opacity : .scale(scale: 0.66, anchor: .bottomTrailing)
                            .combined(with: .opacity).combined(with: .offset(y: 22)))
                }
                controls
                    .opacity(routeVisible ? 0 : 1)
                    .allowsHitTesting(!routeVisible)
                    .accessibilityHidden(routeVisible)
                    .animation(.easeInOut(duration: reduced ? 0.14 : 0.24), value: routeVisible)
            }
            .padding(.horizontal, 14).padding(.top, 6)
            .padding(.bottom, height == .compact ? 27 : 38)
            .frame(maxWidth: 780)
            .padding(.leading, showsSidebar ? layout.sidebar + 24 : 0)
        }
        .overlay(alignment: .leading) {
            if showsSidebar { sidebar }
        }
        .overlay(alignment: .topLeading) {
            if layout.wide && (collapsed || navigation.mapRoute == nil) {
                sidebarButton.padding(collapsed ? 10 : 24)
            }
        }
        .onChange(of: navigation.mapRoute?.id) { id in
            if layout.wide && id != nil { collapsed = false }
        }
        .overlay {
            if !layout.wide, let item = navigation.mapRoute {
                MapRouteDrawer(item: item, topBoundary: (topBarBottom > 0 ? topBarBottom : 62) + 8) {
                    navigation.sheet = nil
                }
                .id(item.id)
                .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .coordinateSpace(name: Self.layoutSpace)
        .onPreferenceChange(MapTopBarBottom.self) { topBarBottom = $0 }
        .animation(reduced ? .easeOut(duration: 0.15) : .easeOut(duration: 0.24), value: navigation.mapRoute?.id)
        .environment(\.colorScheme, theme == .streets || theme == .globe ? scheme : .dark)
        .onChange(of: routeVisible) { visible in if visible { expanded = false } }
        .onChange(of: navigation.tab) { _ in expanded = false }
        .onChange(of: store.flights.isEmpty) { empty in if empty { expanded = false } }
    }

    private var topBar: some View {
        let stats = store.stats.all
        return HStack(spacing: 7) {
            HStack(spacing: 4) {
                metric(stats.count.formatted(), L("航段"), Double(stats.count))
                Divider().frame(height: 20)
                metric(stats.km.formatted(), L("距离 km"), Double(stats.km))
                Divider().frame(height: 20)
                metric(String(format: "%.1f", Double(stats.minutes) / 60), L("时长 h"), Double(stats.minutes))
            }
            .padding(.horizontal, 9).padding(.vertical, 5).frame(minHeight: 48)
            .glass(24)
            .animation(reduced ? nil : .easeInOut(duration: 0.48), value: stats.km)
            Button { navigation.sheet = .newFlight } label: {
                Image(systemName: "plus").font(.title3.bold()).frame(width: 46, height: 46)
                    .foregroundStyle(Color(hex: "07324A")).background(Color.ice.gradient, in: Circle())
                    .shadow(color: .cyan.opacity(0.25), radius: 8, y: 3)
            }.buttonStyle(PressStyle()).accessibilityLabel(L("记录航班"))
            Button { navigation.sheet = .settings } label: {
                Image(systemName: "gearshape").font(.title3).frame(width: 46, height: 46).glass()
            }.buttonStyle(PressStyle()).accessibilityLabel(L("设置"))
        }
    }

    private func metric(_ value: String, _ label: String, _ numeric: Double) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.subheadline, design: .rounded, weight: .bold)).monospacedDigit().counting(numeric)
            Text(label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.55).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        HStack {
            Menu {
                Picker(L("底图"), selection: Binding(get: { theme }, set: { next in
                    if (theme == .globe) != (next == .globe) { viewport.capture(from: theme) }
                    theme = next
                })) {
                    ForEach(MapTheme.allCases) { option in Label(L(option.rawValue), systemImage: option.icon).tag(option) }
                }
            } label: {
                Label(L("底图"), systemImage: theme.icon).padding(.horizontal, 16).frame(height: 46).glass()
            }.foregroundStyle(.primary)
            Spacer()
            if !store.stats.airlines.isEmpty {
                Button {
                    withAnimation(reduced ? .easeOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.72)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        Text(L("航司"))
                        if !navigation.hidden.isEmpty {
                            Text("\(store.stats.airlines.count - navigation.hidden.count)/\(store.stats.airlines.count)")
                                .font(.caption.bold()).foregroundStyle(Color.sky)
                        }
                        Image(systemName: "chevron.up").font(.caption.bold()).rotationEffect(.degrees(expanded ? 180 : 0))
                    }.padding(.horizontal, 16).frame(height: 46).glass()
                }.buttonStyle(PressStyle()).accessibilityValue(expanded ? L("已展开") : L("已折叠"))
            }
        }.font(.subheadline.weight(.semibold))
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Button { navigation.hidden.removeAll() } label: {
                    Text(L("全部")).font(.subheadline.bold()).padding(.horizontal, 12)
                        .frame(height: 44).background(.primary.opacity(0.08), in: Capsule())
                }
                ForEach(store.stats.airlines) { group in
                    let carrier = store.catalog.carrier(group.id)
                    let isOn = !navigation.hidden.contains(group.id)
                    Button {
                        if isOn { navigation.hidden.insert(group.id) }
                        else { navigation.hidden.remove(group.id) }
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(carrier.stripe).frame(width: 11, height: 11)
                            Text(carrier.short)
                            Text(group.count.formatted()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            if isOn { Image(systemName: "checkmark").font(.caption2.bold()) }
                        }.padding(.horizontal, 12).frame(height: 44)
                            .background(carrier.tint.opacity(isOn ? 0.18 : 0.02), in: Capsule())
                            .opacity(isOn ? 1 : 0.58)
                    }.accessibilityValue(isOn ? L("已显示") : L("已隐藏"))
                        .accessibilityAction(named: L("仅显示此航司")) { isolate(group.id) }
                        .contextMenu { Button(L("仅显示此航司")) { isolate(group.id) } }
                }
            }.buttonStyle(PressStyle()).font(.subheadline.weight(.medium)).padding(6)
        }.fixedSize(horizontal: false, vertical: true).glass(28)
    }

    private func isolate(_ code: String) { navigation.hidden = Set(store.stats.airlines.map(\.id)).subtracting([code]) }
}


private struct MapTopBarBottom: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
