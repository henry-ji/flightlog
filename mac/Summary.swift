import Charts
import SwiftUI
import simd

private struct JourneyGlobe: View {
    let tracks: [Track]
    @State private var unavailable = false
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let radius = min(size.width * 0.42, size.height * 0.72)
            let points = tracks.flatMap { [$0.points.first!, $0.points.last!] }
            let camera = GlobeCamera.fit(points.map(\.vector), aspect: 1)
            let x = camera.right
            let y = camera.up
            let front = camera.front
            let model = Projected(tracks, selected: nil, size: size) { sample in
                let p = sample.vector
                guard simd_dot(front, p) > 0 else { return nil }
                return CGPoint(
                    x: size.width / 2 + radius * simd_dot(x, p), y: size.height / 2 - radius * simd_dot(y, p))
            }
            if unavailable {
                Circle().fill(.blue.gradient).frame(width: 2 * radius, height: 2 * radius).position(
                    x: size.width / 2, y: size.height / 2)
            } else {
                Planet(camera: camera, radius: radius, moving: false, light: false) { unavailable = true }
            }
            Canvas { ctx, _ in
                var routes = Path()
                for line in model.lines {
                    for (_, a, b) in line.segments {
                        if routes.currentPoint != a { routes.move(to: a) }
                        routes.addLine(to: b)
                    }
                }
                ctx.stroke(routes, with: .color(.cyan.opacity(0.25)), lineWidth: 4)
                ctx.stroke(routes, with: .color(.cyan), lineWidth: 1.2)
                for (_, p, _) in model.labels {
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
                        with: .color(.cyan.opacity(0.36)))
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(.white))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct Summary: View {
    let data: Insights
    let catalog: Catalog
    @Binding var year: String
    let years: [String]
    let show: (Flight) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var distance = false
    @State private var category = 0
    @State private var hovered: String?
    private var tint: Color { scheme == .dark ? .cyan : .blue }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 785
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(T("飞行统计", "Flight insights")).font(.system(size: 27, weight: .bold, design: .rounded))
                        Spacer()
                        Picker(T("年份", "Year"), selection: $year) {
                            Text(T("全部年份", "All years")).tag("")
                            ForEach(years, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(width: 124).controlSize(.large)
                    }
                    if data.all.count == 0 {
                        ContentUnavailableView(
                            T("暂无航班", "No flights"), systemImage: "chart.bar",
                            description: Text(T("添加航班或调整筛选条件", "Add flights or adjust your filters"))
                        )
                        .frame(minHeight: 320)
                    } else {
                        hero(narrow)
                        let layout =
                            narrow
                            ? AnyLayout(VStackLayout(spacing: 16))
                            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                        layout {
                            trend
                            punctuality.frame(width: narrow ? nil : 265)
                        }
                        layout {
                            ranking
                            records.frame(width: narrow ? nil : 265)
                        }
                    }
                }.frame(maxWidth: 1280).padding(narrow ? 16 : 24).frame(maxWidth: .infinity)
            }
        }
        .background(
            LinearGradient(
                colors: [tint.opacity(0.12), Color.purple.opacity(0.05), tint.opacity(0.04)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ).ignoresSafeArea()
        )
        .onChange(of: year) { hovered = nil }
    }

    func hero(_ narrow: Bool) -> some View {
        let metrics = [
            ("airplane", T("航班", "Flights"), String(data.all.count)),
            ("clock", T("飞行时长", "Flight time"), Clock.duration(data.all.minutes)),
            ("point.topleft.down.to.point.bottomright.curvepath", T("航线", "Routes"), String(data.routes.count)),
            ("mappin.and.ellipse", T("机场", "Airports"), String(data.airports.count)),
            ("globe.asia.australia", T("国家和地区", "Countries & regions"), String(data.countryCount)),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            Label(T("累计飞行里程", "Total distance"), systemImage: "airplane.departure")
                .font(.headline).foregroundStyle(Color(red: 0.43, green: 0.91, blue: 1))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(data.all.km.formatted()).font(
                    .system(size: narrow ? 41 : 54, weight: .bold, design: .rounded)
                )
                .contentTransition(.numericText())
                Text("km").font(.title2.bold()).foregroundStyle(.white.opacity(0.8))
            }.padding(.vertical, 4)
            Text(
                T("相当于绕地球 ", "Equivalent to ") + String(format: "%.2f", Double(data.all.km) / 40075)
                    + T(" 圈", " trips around Earth")
            )
            .foregroundStyle(.white.opacity(0.86))
            Spacer()
            HStack(spacing: 0) {
                ForEach(metrics.indices, id: \.self) { i in
                    if i > 0 { Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 32) }
                    VStack(spacing: 5) {
                        Text(metrics[i].2).font(
                            .system(size: narrow ? 15 : 18, weight: .semibold, design: .rounded))
                        Label(metrics[i].1, systemImage: metrics[i].0).font(.caption).foregroundStyle(
                            .white.opacity(0.85))
                    }.frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.67)
                }
            }.padding(.vertical, 12).background(.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 16))
                .panel(16)
                .environment(\.colorScheme, .dark)
        }
        .foregroundStyle(.white).padding(narrow ? 16 : 23).frame(height: narrow ? 228 : 255)
        .background {
            GeometryReader { geo in
                let navy = Color(red: 0.025, green: 0.065, blue: 0.15)
                ZStack(alignment: .trailing) {
                    navy
                    JourneyGlobe(tracks: Track.make(data.all.flights, catalog))
                        .frame(width: geo.size.width * 0.60, height: geo.size.height * 1.38)
                        .offset(y: -geo.size.height * 0.30)
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.035, green: 0.20, blue: 0.39), location: 0),
                            .init(color: navy, location: 0.41), .init(color: navy.opacity(0), location: 0.68),
                        ],
                        startPoint: .leading, endPoint: .trailing)
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 24)).panel(24)
        .animation(reduced ? nil : .easeOut(duration: 0.35), value: data.all.km)
    }

    private var periods: [FlightGroup] {
        if year.isEmpty { return data.periods }
        return (1...12).map { month in
            let key = String(format: "%02d", month)
            return data.periods.first { $0.id == key } ?? FlightGroup(key, flights: [])
        }
    }

    private var trend: some View {
        let series = periods
        let peak = series.max { ($0.count, $0.id) < ($1.count, $1.id) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(year.isEmpty ? T("年度趋势", "By year") : T("月度趋势", "By month")).font(.title3.bold())
                Spacer()
                Picker(T("指标", "Metric"), selection: $distance) {
                    Text(T("航班", "Flights")).tag(false)
                    Text(T("里程", "Distance")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            if let point = series.first(where: { $0.id == hovered })
                ?? (distance ? series.max(by: { $0.km < $1.km }) : peak)
            {
                HStack(spacing: 8) {
                    Text(point.id + (year.isEmpty ? T(" 年", "") : T(" 月", ""))).bold().foregroundStyle(tint)
                    Text(String(point.count) + T(" 个航班", " flights"))
                    Text("·")
                    Text(point.km.formatted() + " km")
                }.foregroundStyle(.secondary).monospacedDigit()
            }
            Chart(series) { group in
                BarMark(
                    x: .value("Period", group.id), y: .value("Value", distance ? group.km : group.count),
                    width: .ratio(0.55)
                )
                .cornerRadius(6)
                .foregroundStyle(LinearGradient(colors: [.cyan, .blue], startPoint: .top, endPoint: .bottom))
                .opacity(hovered == nil || hovered == group.id ? 1 : 0.45)
            }.chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                            if case .active(let point) = phase, let frame = proxy.plotFrame {
                                hovered = proxy.value(atX: point.x - geo[frame].minX, as: String.self)
                            } else {
                                hovered = nil
                            }
                        }
                    }
                }
                #if os(iOS)
                .chartXSelection(value: $hovered)
                #endif
                .animation(reduced ? nil : .easeInOut(duration: 0.28), value: distance)
        }.padding(18).frame(maxWidth: .infinity).frame(height: 244).panel()
    }

    private var punctuality: some View {
        let late = data.delays.count - data.onTime
        let rows = [
            (T("提前", "Early"), data.early, Color.teal),
            (T("准点", "On time"), data.onTime - data.early, Color.blue),
            (T("延误", "Late"), late, Color.orange),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            Text(T("到达准点率", "On-time arrivals")).font(.title3.bold())
            ZStack {
                Circle().stroke(.secondary.opacity(0.12), lineWidth: 13).padding(7)
                Chart(rows, id: \.0) { item in
                    if item.1 > 0 {
                        SectorMark(angle: .value("Flights", item.1), innerRadius: .ratio(0.79), angularInset: 1)
                            .cornerRadius(4).foregroundStyle(item.2)
                    }
                }
                VStack(spacing: 1) {
                    Text(data.punctuality?.formatted(.percent.precision(.fractionLength(0))) ?? "—")
                        .font(.system(size: 27, weight: .bold, design: .rounded))
                    Text(String(data.delays.count) + T(" 段有记录", " recorded")).font(.caption).foregroundStyle(
                        .secondary)
                }
            }.frame(height: 133).frame(maxWidth: .infinity)
            HStack {
                ForEach(rows, id: \.0) { item in
                    VStack(spacing: 3) {
                        Text("\(item.1)").bold()
                        HStack(spacing: 4) {
                            Circle().fill(item.2).frame(width: 7, height: 7)
                            Text(item.0).font(.caption)
                        }
                    }.frame(maxWidth: .infinity)
                }
            }
        }.padding(18).frame(maxWidth: .infinity).frame(height: 244).panel()
            .help(T("准点率包含提前和晚到不超过 15 分钟的航班", "Includes early arrivals and delays up to 15 minutes"))
    }

    private var ranking: some View {
        let groups = [data.airlines, data.airports, data.models, data.routes][category]
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(T("飞行排行", "Rankings")).font(.title3.bold())
                Spacer()
                Picker(T("分类", "Category"), selection: $category) {
                    Text(T("航空公司", "Airlines")).tag(0)
                    Text(T("机场", "Airports")).tag(1)
                    Text(T("机型", "Aircraft")).tag(2)
                    Text(T("航线", "Routes")).tag(3)
                }.labelsHidden().frame(width: 130)
            }
            ForEach(Array(groups.prefix(5).enumerated()), id: \.element.id) { index, group in
                HStack(spacing: 10) {
                    Text(String(format: "%02d", index + 1)).font(.caption.monospacedDigit()).foregroundStyle(
                        .secondary)
                    HStack(spacing: 6) {
                        #if os(iOS)
                        if category == 0 { CarrierMark(code: group.id, carrier: catalog.carrier(group.id), size: 18) }
                        #else
                        if category == 0,
                            let url = Bundle.main.url(
                                forResource: group.id, withExtension: "png", subdirectory: "airlines"),
                            let logo = NSImage(contentsOf: url)
                        {
                            Image(nsImage: logo).resizable().scaledToFit().frame(width: 16, height: 16)
                        }
                        #endif
                        Text(category == 0 ? catalog.carrier(group.id).short : group.id)
                    }.lineLimit(1).frame(width: 125, alignment: .leading)
                    GeometryReader { box in
                        Capsule().fill(.secondary.opacity(0.12)).overlay(alignment: .leading) {
                            Capsule().fill(tint.gradient).frame(
                                width: box.size.width * CGFloat(group.count) / CGFloat(groups[0].count))
                        }
                    }.frame(height: 7)
                    Text("\(group.count)").bold().monospacedDigit().frame(minWidth: 23, alignment: .trailing)
                }
            }
        }.padding(18).frame(maxWidth: .infinity, minHeight: 225, alignment: .topLeading).panel()
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(T("飞行之最", "Flight records")).font(.title3.bold())
            record(data.longest, T("最长飞行", "Longest flight"), "arrow.up.right")
            Divider()
            record(data.shortest, T("最短飞行", "Shortest flight"), "arrow.down.right")
        }.padding(18).frame(maxWidth: .infinity, minHeight: 225, alignment: .topLeading).panel()
    }

    @ViewBuilder func record(_ flight: Flight?, _ title: String, _ icon: String) -> some View {
        if let f = flight {
            Button {
                show(f)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(title).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(Clock.duration(f.durationMin)).font(.caption.bold()).foregroundStyle(tint)
                    }
                    HStack {
                        Text(f.dep + " → " + f.arr).font(.headline)
                        Spacer()
                        Image(systemName: icon).foregroundStyle(tint)
                    }
                    Text(f.date + "  ·  " + f.num).font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(L("在地图上查看"))
        } else {
            Text(T("暂无时长记录", "No duration recorded")).foregroundStyle(.secondary)
        }
    }
}
