import SwiftUI
import Charts

struct InsightsScreen: View {
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @Environment(\.flightWorkspace) private var layout
    @State private var year = ""
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        NavigationStack {
            ScrollView {
                if store.flights.isEmpty {
                    EmptySky(title: L("飞行报告等待起飞"), subtitle: L("记录航班后，在这里查看里程和准点率。"), actionTitle: L("记录航班")) {
                        navigation.sheet = .newFlight
                    }.padding(.top, 60)
                } else {
                    let period = store.stats.periods.first { $0.id == year }
                    let stats = period.map { Insights($0.flights, in: store.catalog, monthly: true) } ?? store.stats
                    VStack(alignment: .leading, spacing: 16) {
                        Menu {
                            Picker(L("统计区间"), selection: $year) {
                                Text(L("全部年份")).tag("")
                                ForEach(store.stats.periods.reversed()) { value in Text(value.id + L(" 年")).tag(value.id) }
                            }
                        } label: {
                            HStack {
                                Image(systemName: "calendar")
                                Text(year.isEmpty ? L("全部年份") : year + L(" 年"))
                                Image(systemName: "chevron.down").font(.caption.bold())
                            }.font(.subheadline.bold()).padding(.horizontal, 14).frame(minHeight: 42).glass()
                        }
                        if layout.wide {
                            dashboard(stats)
                        } else {
                            DistanceHero(stats: stats).liftIn()
                            footprint(stats).liftIn(1)
                            TrendChart(stats: stats, year: year).id(year).liftIn(2)
                            punctuality(stats).liftIn(3)
                            RankingCard(title: L("航空公司"), symbol: "airplane", groups: stats.airlines, kind: .airline).liftIn(4)
                            RankingCard(title: L("常用机场"), symbol: "mappin.and.ellipse", groups: stats.airports, kind: .airport)
                            RankingCard(title: L("高频航线"), symbol: "point.topleft.down.curvedto.point.bottomright.up",
                                        groups: stats.routes, kind: .route)
                            fleet(stats)
                            highlights(stats)
                        }
                    }
                    .frame(maxWidth: layout.wide ? 1480 : 780)
                    .padding(.horizontal, 16).frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                        .animation(reduced ? nil : .easeInOut(duration: 0.35), value: year)
                }
            }
            .background(SkyBackground())
            .navigationTitle(L("飞行总结"))
            .toolbar { PageActions() }
            .onChange(of: store.stats.periods.map(\.id)) { if !$0.contains(year) { year = "" } }
        }
    }

    private func dashboard(_ stats: Insights) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 16) {
                DistanceHero(stats: stats)
                TrendChart(stats: stats, year: year).id(year)
                if layout.columns == 2 { footprint(stats); fleet(stats) }
                highlights(stats)
            }.frame(maxWidth: .infinity)
            VStack(spacing: 16) {
                if layout.columns == 3 { footprint(stats) } else { punctuality(stats) }
                RankingCard(title: L("航空公司"), symbol: "airplane", groups: stats.airlines, kind: .airline)
                RankingCard(title: L("常用机场"), symbol: "mappin.and.ellipse", groups: stats.airports, kind: .airport)
                if layout.columns == 2 { routes(stats) }
            }.frame(maxWidth: .infinity)
            if layout.columns == 3 {
                VStack(spacing: 16) {
                    punctuality(stats)
                    routes(stats)
                    fleet(stats)
                }.frame(maxWidth: .infinity)
            }
        }
    }

    private func routes(_ stats: Insights) -> some View {
        RankingCard(title: L("高频航线"), symbol: "point.topleft.down.curvedto.point.bottomright.up",
                    groups: stats.routes, kind: .route)
    }

    func footprint(_ stats: Insights) -> some View {
        VStack(spacing: 18) {
            HStack {
                Metric(name: L("机场"), value: stats.airports.count.formatted())
                Metric(name: L("国家 / 地区"), value: stats.countryCount.formatted())
                Metric(name: L("航司"), value: stats.airlines.count.formatted())
                Metric(name: L("机型"), value: stats.models.count.formatted())
            }
            Divider()
            HStack(spacing: 22) {
                Ring(progress: Double(stats.domestic) / Double(max(1, stats.all.count)), color: .sky,
                     track: .orange.opacity(0.74), text: L("{0} 段", "\(stats.all.count)"),
                     unknown: Double(stats.unknown) / Double(max(1, stats.all.count)))
                VStack(spacing: 10) {
                    legend(L("国内航线"), stats.domestic, .sky)
                    legend(L("国际 / 地区"), stats.international, .orange)
                    if stats.unknown > 0 { legend(L("未分类"), stats.unknown, .secondary) }
                }
            }
        }.padding(18).card()
    }

    func legend(_ label: String, _ count: Int, _ color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(L("{0} 段", "\(count)")).fontWeight(.semibold)
        }.font(.subheadline)
    }

    func punctuality(_ s: Insights) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionLabel(label: L("准点与延误"), symbol: "clock.badge.checkmark")
            if let ratio = s.punctuality, let mean = s.meanDelay {
                HStack(spacing: 24) {
                    Ring(progress: ratio, color: .positive, track: .positive.opacity(0.12), text: "\(Int((ratio * 100).rounded()))%")
                    VStack(spacing: 8) {
                        LabeledContent(L("准点到达"), value: "\(s.onTime) / \(s.delays.count)")
                        LabeledContent(L("提前到达"), value: L("{0} 段", "\(s.early)"))
                        LabeledContent(L("平均到达偏差"), value: Clock.delay(mean))
                    }.font(.subheadline)
                }
                LabeledContent(L("累计实际飞行"), value: Clock.duration(s.actualMinutes))
                if s.delays.count > s.onTime {
                    Divider()
                    ForEach(delayGroups(s)) { group in
                        Button { navigation.open(group.flights, title: group.id) } label: {
                            HStack {
                                Text(group.id)
                                Spacer()
                                Text(L("{0} 段", "\(group.count)")).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption)
                            }.font(.subheadline).frame(minHeight: 34)
                        }
                    }
                }
                if let f = s.worst, let delay = f.arrDelayMin, delay > 0 {
                    link(L("最晚到达"), flight: f, description: Clock.delay(delay))
                }
                Text(L("按实际到达晚于计划不超过 15 分钟计算。仅包含已记录到达时刻的航段。"))
                    .font(.caption).foregroundStyle(.secondary)
            } else { Text(L("补充实际到达时间后即可查看准点率。")).foregroundStyle(.secondary) }
        }.padding(18).card()
    }

    private func delayGroups(_ stats: Insights) -> [FlightGroup] {
        let flights = stats.all.flights
        return [FlightGroup(L("延误 16–59 分钟"), flights: flights.filter { (16...59).contains($0.arrDelayMin ?? 0) }),
                FlightGroup(L("延误 1–2 小时"), flights: flights.filter { (60...119).contains($0.arrDelayMin ?? 0) }),
                FlightGroup(L("延误 2 小时及以上"), flights: flights.filter { ($0.arrDelayMin ?? 0) >= 120 })]
            .filter { !$0.flights.isEmpty }
    }

    func fleet(_ s: Insights) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            SectionLabel(label: L("机型档案"), symbol: "airplane.circle")
            ForEach(s.makers) { maker in
                DisclosureGroup {
                    ForEach(FlightGroup.ranked(maker.flights) { Aircraft($0.aircraft).family }) { family in
                        DisclosureGroup {
                            ForEach(FlightGroup.ranked(family.flights) { $0.aircraft.or(L("未知机型")) }) { model in
                                Button { navigation.open(model.flights, title: model.id) } label: {
                                    HStack {
                                        Text(model.id)
                                        Spacer()
                                        Text(L("{0} 段", "\(model.count)"))
                                        Image(systemName: "chevron.right").font(.caption)
                                    }.font(.subheadline).padding(.vertical, 8)
                                }
                            }
                        } label: { LabeledContent(family.id, value: L("{0} 段", "\(family.count)")).font(.subheadline) }
                        .padding(.leading, 12).padding(.top, 8)
                    }
                } label: { LabeledContent(maker.id, value: L("{0} 段 · {1}", "\(maker.count)", "\(Clock.duration(maker.minutes))")) }
            }
        }.padding(18).card()
    }

    func highlights(_ s: Insights) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(label: L("飞行之最"), symbol: "sparkles")
            if let f = s.longest { link(L("最长"), flight: f, description: Clock.duration(f.durationMin)) }
            if let f = s.shortest { link(L("最短"), flight: f, description: Clock.duration(f.durationMin)) }
            if let f = s.all.flights.max(by: { $0.distanceKm < $1.distanceKm }) {
                link(L("最远"), flight: f, description: f.distanceKm.formatted() + " km")
            }
        }.padding(18).card()
    }

    func link(_ title: String, flight: Flight, description: String) -> some View {
        Button { navigation.sheet = .detail(flight.id) } label: {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Text(flight.dep + " → " + flight.arr).fontWeight(.semibold)
                Spacer(minLength: 2)
                Text(description)
                Image(systemName: "chevron.right").font(.caption)
            }.font(.subheadline).lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 36)
        }
    }
}

private struct Metric: View {
    let name: String, value: String

    var body: some View {
        VStack(spacing: 6) {
            Text(value).font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
            Text(name).font(.caption).opacity(0.78)
        }.lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity)
    }
}

private struct Ring: View {
    let progress: Double, color: Color, track: Color, text: String
    var unknown = 0.0
    @State private var loaded = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: 9)
            if unknown > 0 {
                Circle().trim(from: 1 - unknown, to: 1)
                    .stroke(Color.gray, lineWidth: 9).rotationEffect(.degrees(-90))
            }
            Circle().trim(from: 0, to: loaded || reduced ? progress : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(text).font(.system(.headline, design: .rounded).bold()).minimumScaleFactor(0.6).lineLimit(1).padding(7)
        }.frame(width: 84, height: 84)
            .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 1.1)) { loaded = true } }
    }
}

private struct DistanceHero: View {
    let stats: Insights
    @State private var arrived = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("总飞行距离"), systemImage: "globe.asia.australia.fill").font(.subheadline.weight(.medium)).foregroundStyle(Color.ice)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(stats.all.km.formatted()).font(.system(size: 43, weight: .bold, design: .rounded))
                    .monospacedDigit().counting(Double(stats.all.km))
                Text("km").font(.headline)
            }.lineLimit(1).minimumScaleFactor(0.50).padding(.trailing, 65)
            Text(L("相当于绕地球 {0} 圈", "\(String(format: "%.2f", Double(stats.all.km) / 40075))")).font(.subheadline).opacity(0.86)
            Divider().overlay(.white.opacity(0.2)).padding(.vertical, 6)
            HStack {
                Metric(name: L("航程"), value: L("{0} 段", "\(stats.all.count)"))
                Metric(name: L("飞行时长"), value: String(format: "%.1f h", Double(stats.all.minutes) / 60))
                Metric(name: L("航线"), value: L("{0} 条", "\(stats.routes.count)"))
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .background(alignment: .topTrailing) {
            ZStack {
                ForEach(1...5, id: \.self) { i in
                    Ellipse().stroke(Color.ice.opacity(0.32), lineWidth: 0.8).frame(width: CGFloat(i) * 31, height: 155)
                }
                ForEach(-2...2, id: \.self) { i in
                    Ellipse().stroke(Color.ice.opacity(0.25), lineWidth: 0.8)
                        .frame(width: sqrt(155 * 155 - CGFloat(i * i) * 1600), height: 30).offset(y: CGFloat(i) * 20)
                }
                Circle().stroke(.white.opacity(0.38), style: StrokeStyle(lineWidth: 1, dash: [4,4])).frame(width: 188, height: 188)
                Image(systemName: "airplane").foregroundStyle(Color.ice).shadow(color: .cyan, radius: 7)
                    .offset(y: -94).rotationEffect(.degrees(arrived || reduced ? -62 : -185))
            }.rotationEffect(.degrees(-22)).offset(x: 68, y: -37).allowsHitTesting(false)
        }
        .background(LinearGradient(colors: [Color(hex: "101E3C"), Color(hex: "104268"), Color(hex: "137989")],
                                   startPoint: .bottomLeading, endPoint: .topTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 1.65)) { arrived = true } }
    }
}

private struct TrendChart: View {
    let stats: Insights
    let year: String
    @State private var loaded = false
    @State private var distance = false
    @EnvironmentObject private var navigation: FlightNavigation
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                SectionLabel(label: year.isEmpty ? L("年度航迹") : L("月度航迹"), symbol: "chart.bar")
                Spacer()
                Picker(L("指标"), selection: $distance) {
                    Text(L("航段")).tag(false)
                    Text(L("里程")).tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 136)
            }
            Chart(stats.periods) { period in
                let value = distance ? period.km : period.count
                BarMark(x: .value(L("时间"), period.id), y: .value(L("数值"), loaded || reduced ? value : 0),
                        width: .fixed(min(36, 180 / CGFloat(max(1, stats.periods.count)))))
                .foregroundStyle(LinearGradient(colors: [.sky, .sky.opacity(0.38)], startPoint: .top, endPoint: .bottom))
                .cornerRadius(5)
                .accessibilityLabel(period.id + (year.isEmpty ? L(" 年") : L(" 月")))
                .accessibilityValue(value.formatted() + (distance ? L(" 公里") : L(" 段")))
            }
            .frame(height: 164)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onTapGesture { point in
                            let x = point.x - geo[proxy.plotAreaFrame].minX
                            if let label: String = proxy.value(atX: x),
                               let group = stats.periods.first(where: { $0.id == label }) { open(group) }
                        }
                }
            }
            .animation(reduced ? nil : .easeOut(duration: 0.42), value: distance)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(stats.periods) { period in
                        Button { open(period) } label: {
                            Text(L("{0}{1} · {2} 段 · {3} km", "\(period.id)", "\(year.isEmpty ? L(" 年") : L(" 月"))", "\(period.count)", "\(period.km.formatted())"))
                                .font(.caption.bold()).padding(10).background(.quaternary, in: Capsule())
                        }
                    }
                }
            }
        }.padding(18).card()
            .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.85).delay(0.08)) { loaded = true } }
    }

    func open(_ period: FlightGroup) {
        navigation.open(period.flights, title: year.isEmpty ? period.id + L(" 年") : L("{0} 年 {1} 月", "\(year)", "\(period.id)"))
    }
}

private struct RankingCard: View {
    enum Kind { case airline, airport, route }
    let title: String, symbol: String, groups: [FlightGroup], kind: Kind
    @State private var expanded = false
    @EnvironmentObject private var store: FlightStore
    @EnvironmentObject private var navigation: FlightNavigation
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var ready = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(label: title, symbol: symbol)
            ForEach(groups.prefix(expanded ? groups.count : 5)) { group in
                let carrier = store.catalog.carrier(group.id)
                let label = kind == .airline ? carrier.name : (kind == .airport ? "\(group.id)  \(store.catalog.airports[group.id]?.place ?? "")" : group.id)
                Button { navigation.open(group.flights, title: label) } label: {
                    HStack(spacing: 12) {
                        if kind == .airline { CarrierMark(code: group.id, carrier: carrier) }
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(label).font(.subheadline.weight(.medium)).lineLimit(1)
                                Spacer()
                                Text(L(kind == .airport ? "{0} 次" : "{0} 段", "\(group.count)"))
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            GeometryReader { geo in
                                let fraction = CGFloat(group.count) / CGFloat(max(1, groups.first?.count ?? 1))
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.quaternary)
                                    Capsule().fill(kind == .airline ? carrier.tint : Color.sky)
                                        .frame(width: (ready || reduced) ? geo.size.width * fraction : 0)
                                }
                            }.frame(height: 5)
                            if kind == .airline {
                                Text("\(group.km.formatted()) km · \(Clock.duration(group.minutes))").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }.frame(minHeight: 42)
                }.buttonStyle(PressStyle())
            }
            if groups.count > 5 {
                Button(expanded ? L("收起") : L("查看全部 {0} 项", "\(groups.count)")) {
                    withAnimation(reduced ? nil : .spring(response: 0.38, dampingFraction: 0.88)) { expanded.toggle() }
                }.font(.subheadline.bold()).frame(maxWidth: .infinity)
            }
        }.padding(18).card()
            .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.85)) { ready = true } }
    }
}
