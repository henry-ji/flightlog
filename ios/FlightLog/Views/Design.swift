import SwiftUI

extension Color {
    init(hex: String) {
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = raw.count == 6 ? UInt64(raw, radix: 16) ?? 0x24BADB : 0x24BADB
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }

    var rgb: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(255 * min(max(r,0),1)), Int(255 * min(max(g,0),1)), Int(255 * min(max(b,0),1)))
    }

    static func adaptive(_ light: String, _ dark: String) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light))
        })
    }

    static let sky = adaptive("006F96", "60DFF7")
    static let surface = adaptive("F1F5F9", "080F1B")
    static let deck = adaptive("FFFFFF", "142133")
    static let positive = adaptive("00795B", "61E5B1")
    static let late = adaptive("B3431D", "FFA071")
    static let ice = Color(hex: "70E9FF")
}

extension Airline {
    var tint: Color { Color(hex: color) }
    var second: Color { Color(hex: color2 ?? color) }
    var stripe: LinearGradient {
        LinearGradient(colors: [tint, second], startPoint: .leading, endPoint: .trailing)
    }
}

struct SkyBackground: View {
    var body: some View {
        ZStack {
            Color.surface
            LinearGradient(colors: [Color.sky.opacity(0.11), .clear, .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
        }.ignoresSafeArea()
    }
}

extension View {
    @ViewBuilder func glass(_ radius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 0.6))
        }
    }

    @ViewBuilder func routeDetailPanel(_ mapGlass: Bool, _ radius: CGFloat = 24) -> some View {
        if mapGlass {
            background { RouteCardGlass(radius: radius).allowsHitTesting(false) }
        } else { card(radius) }
    }

    @ViewBuilder func mapRouteDrawerGlass(
        _ shape: RoundedRectangle, progress: CGFloat, opaque: Bool
    ) -> some View {
        let frost = MapRouteFrost(progress: progress)
        if opaque {
            background(Color.surface, in: shape)
        } else if #available(iOS 26.0, *) {
            background {
                Color.clear.glassEffect(.clear, in: shape)
                    .background {
                        ZStack {
                            shape.fill(.ultraThinMaterial).opacity(frost.light)
                            shape.fill(.regularMaterial).opacity(frost.full)
                        }
                    }
            }
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(.regularMaterial).opacity(frost.full)
                }
            }
        }
    }

    func card(_ radius: CGFloat = 24) -> some View {
        modifier(PanelStyle(radius: radius))
    }

    fileprivate func deckCard(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.background(Color.deck, in: shape)
            .overlay(shape.stroke(.primary.opacity(0.065), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.045), radius: 9, y: 4)
    }

    func page() -> some View { frame(maxWidth: 780).padding(.horizontal, 16).frame(maxWidth: .infinity) }

    func trouble(_ message: Binding<String?>) -> some View {
        alert(L("未能完成操作"), isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button(L("知道了")) { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }

    func liftIn(_ index: Int = 0) -> some View { modifier(LiftIn(index: index)) }

    @ViewBuilder func counting(_ value: Double) -> some View {
        if #available(iOS 17.0, *) { contentTransition(.numericText(value: value)) }
        else { self }
    }

    func inputCode() -> some View {
        textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(.asciiCapable)
    }

    func sheetSurface() -> some View {
        scrollContentBackground(.hidden).background(SkyBackground()).scrollDismissesKeyboard(.interactively)
    }
}

// Give each ticket and detail section its own lens. Keep the text and controls
// above it, independent of the drawer's changing backdrop and drag gesture.
private struct RouteCardGlass: View {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if opaque {
            shape.fill(Color.deck)
                .overlay { shape.strokeBorder(.primary.opacity(0.14), lineWidth: 1) }
        } else if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.clear.tint(Color.deck.opacity(0.18)), in: shape)
                // Soften map labels behind the text while keeping the refracting rim clear.
                .background { shape.inset(by: 4).fill(.ultraThinMaterial).opacity(0.48) }
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08),
                                                               .white.opacity(0.24)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing),
                                       lineWidth: 0.8)
                }
        }
    }
}

private struct LiftIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false
    let index: Int

    func body(content: Content) -> some View {
        content
            .opacity(appeared || reduced ? 1 : 0)
            .scaleEffect(appeared || reduced ? 1 : 0.976, anchor: .bottom)
            .offset(y: appeared || reduced ? 0 : 14)
            .onAppear {
                withAnimation(reduced ? nil : .spring(response: 0.48, dampingFraction: 0.85).delay(Double(min(index, 5)) * 0.045)) {
                    appeared = true
                }
            }
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduced ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.80 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.76), value: configuration.isPressed)
    }
}

struct CarrierMark: View {
    let code: String
    let carrier: Airline
    var size: CGFloat = 30
    private static let images = NSCache<NSString, UIImage>()

    private var image: UIImage? {
        let key = (code + String(carrier.logo?.hashValue ?? 0)) as NSString
        if let cached = Self.images.object(forKey: key) { return cached }
        var value: UIImage?
        if let raw = carrier.logo, raw.hasPrefix("data:image/png;base64,"), raw.count < 400000,
           let data = Data(base64Encoded: String(raw.dropFirst(22))) {
            value = UIImage(data: data)
        }
        if value == nil, code.matches("^[A-Z0-9]{2}$") {
            value = UIImage(named: "airlines/\(code).png")
        }
        if let value { Self.images.setObject(value, forKey: key) }
        return value
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(size * 0.1).background(.white)
            } else {
                Text(code.or("✈")).font(.system(size: size * 0.4, weight: .heavy, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.45).frame(width: size, height: size)
                    .foregroundStyle(.primary).background(carrier.tint.opacity(0.24))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct DelayLabel: View {
    let minutes: Int
    var body: some View {
        let color: Color = minutes <= 0 ? .positive : minutes <= 15 ? .sky : .late
        Text(Clock.delay(minutes)).font(.caption2.bold()).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.12), in: Capsule())
    }
}

private struct Arc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX, y: -rect.height))
        return path
    }
}

/// A takeoff trace follows the same quadratic curve as the printed itinerary.
struct RouteTrace: View, Animatable {
    let carrier: Airline
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let t = min(1, max(0, progress))
            let x = w * t, y = h * pow(1 - 2 * t, 2)
            ZStack(alignment: .topLeading) {
                Arc().stroke(.secondary.opacity(0.42), style: StrokeStyle(lineWidth: 1.25, dash: [3, 4]))
                Arc().trim(from: 0, to: t).stroke(carrier.stripe, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ForEach([CGFloat.zero, w], id: \.self) { at in
                    Circle().fill(at == 0 ? carrier.tint : carrier.second).frame(width: 6, height: 6).position(x: at, y: h)
                }
                Image(systemName: "airplane").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.sky)
                    .shadow(color: carrier.tint.opacity(0.5), radius: 5)
                    .rotationEffect(.radians(atan2(4 * h * (2 * t - 1), max(1,w))))
                    .position(x: x, y: y)
            }
        }.accessibilityHidden(true)
    }
}

struct Itinerary: View {
    let flight: Flight
    let catalog: Catalog
    var animated = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var takeoff = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            airport(flight.dep, left: true)
            VStack(spacing: 7) {
                RouteTrace(carrier: catalog.carrier(flight), progress: !animated || reduced || takeoff ? 0.53 : 0)
                    .frame(height: 17).padding(.top, 8)
                Text(Clock.duration(flight.durationMin)).font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: 120)
            airport(flight.arr, left: false)
        }
        .onAppear {
            if animated && !reduced { withAnimation(.easeInOut(duration: 0.95)) { takeoff = true } }
        }
    }

    private func airport(_ code: String, left: Bool) -> some View {
        VStack(alignment: left ? .leading : .trailing, spacing: 3) {
            Text(code.or("···")).font(.system(.title, design: .rounded, weight: .bold))
            Text(catalog.airports[code]?.place ?? (left ? L("出发机场") : L("到达机场")))
                .font(.subheadline).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity, alignment: left ? .leading : .trailing)
    }
}

struct EmptySky: View {
    let title: String, subtitle: String, actionTitle: String
    let action: () -> Void
    @State private var launched = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                ForEach(1...3, id: \.self) { i in
                    Circle().stroke(Color.sky.opacity(0.45 / Double(i)), lineWidth: 1)
                        .frame(width: CGFloat(28 * i), height: CGFloat(28 * i))
                }
                Image(systemName: "airplane").font(.title).foregroundStyle(Color.sky)
                    .rotationEffect(.degrees(-32))
                    .offset(x: launched || reduced ? 0 : -18, y: launched || reduced ? 0 : 12)
            }
            Text(title).font(.title3.bold())
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(actionTitle, action: action).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top, 4)
        }
        .padding(22)
        .onAppear { withAnimation(.spring(response: 0.75, dampingFraction: 0.68)) { launched = true } }
    }
}

struct SectionLabel: View {
    let label: String, symbol: String
    var body: some View { Label(label, systemImage: symbol).font(.headline).foregroundStyle(.primary).textCase(nil) }
}

struct CloseSheet: View {
    @Environment(\.dismiss) var dismiss
    var body: some View {
        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel(L("关闭"))
    }
}


private struct MapRouteFrost {
    let light: Double
    let full: Double

    init(progress: CGFloat) {
        let t = Double(min(1, max(0, progress)))
        light = 0.22 + 0.08 * t
        full = 0.72 * t
    }
}

private enum WorkspaceKey: EnvironmentKey {
    static let defaultValue = FlightWorkspace()
}

extension EnvironmentValues {
    var flightWorkspace: FlightWorkspace {
        get { self[WorkspaceKey.self] }
        set { self[WorkspaceKey.self] = newValue }
    }
}

private struct PanelStyle: ViewModifier {
    @Environment(\.flightWorkspace) var layout
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorSchemeContrast) var contrast
    let radius: CGFloat

    func body(content: Content) -> some View {
        if layout.wide && !opaque && contrast != .increased {
            content.glass(radius)
        } else {
            content.deckCard(radius)
        }
    }
}
