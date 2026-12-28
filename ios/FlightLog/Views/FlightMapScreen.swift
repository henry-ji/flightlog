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

struct FlightMapScreen: View {
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.colorScheme) private var scheme
    @AppStorage("map.style") private var theme = MapTheme.globe
    @State private var expanded = false
    @State private var topBarBottom: CGFloat = 0
    private static let layoutSpace = "flightlog-map-layout"

    var body: some View {
        let routeVisible = navigation.mapRoute != nil
        ZStack {
            if theme == .globe {
                FlightGlobe(book: store.book, catalog: store.catalog, hidden: navigation.hidden, focus: navigation.focus,
                            reduced: reduced, onSelect: { navigation.open($0, title: $1) },
                            onFailure: { theme = .dark })
                    .ignoresSafeArea()
            } else {
                RouteMap(book: store.book, catalog: store.catalog, theme: theme,
                         hidden: navigation.hidden, focus: navigation.focus,
                         reduced: reduced, onSelect: { navigation.open($0, title: $1) })
                    .ignoresSafeArea(edges: .top)
            }
            VStack(spacing: 10) {
                topBar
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
        }
        .overlay {
            if let item = navigation.mapRoute {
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
                Picker(L("底图"), selection: $theme) {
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
