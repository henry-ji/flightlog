import MapKit
import SwiftUI
import simd

extension Color {
    init(carrier hex: String) {
        guard let n = Int(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else {
            self = .cyan
            return
        }
        self.init(red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
}

struct Track {
    let lights: RouteLights
    let flight: Flight
    struct Sample {
        let lat: Double
        let lon: Double
        let vector: GlobeCamera.Vector
        let map: MKMapPoint

        init(_ point: (lat: Double, lon: Double)) {
            lat = point.lat
            lon = point.lon
            vector = GlobeCamera.vector(point.lat, point.lon)
            map = MKMapPoint(CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon))
        }
    }
    let points: [Sample]
    struct Band {
        let primary: Color
        let secondary: Color?
        let count: Int
    }
    let colors: [Band]

    // Match the desktop globe and flat map in screen space, independent of arc sampling.
    func pattern(length: CGFloat, globe: Bool) -> [(offset: CGFloat, size: CGFloat)] {
        // Keep stripe boundaries continuous when the line grows past another repeat.
        let period = min(length, globe ? max(44, CGFloat(colors.count) * 17) : 34)
        let total = CGFloat(colors.reduce(0) { $0 + $1.count })
        var offset: CGFloat = 0
        return colors.map { band in
            let size = period * CGFloat(band.count) / total
            defer { offset += size }
            return (offset, size)
        }
    }

    static func make(_ flights: [Flight], _ catalog: Catalog) -> [Track] {
        Dictionary(grouping: flights, by: \.route).values.compactMap { group in
            let ordered = group.sorted { ($0.date, $0.depTime, $0.id) < ($1.date, $1.depTime, $1.id) }
            guard let f = ordered.last,
                let a = catalog.airports[f.dep], let b = catalog.airports[f.arr]
            else { return nil }
            let colors = FlightGroup.ranked(group, by: \.airline).map { carrier in
                let c = catalog.carrier(carrier.flights[0])
                return Band(
                    primary: Color(carrier: c.color), secondary: c.color2.map(Color.init(carrier:)),
                    count: carrier.count)
            }
            return Track(
                lights: RouteLights(reverse: ordered.map { $0.dep != f.dep }), flight: f,
                points: RouteGeometry.arc(from: a, to: b).map(Sample.init), colors: colors)
        }.sorted { $0.flight.route < $1.flight.route }
    }
}

struct Projected {
    struct Line {
        let track: Track
        let pixels: [CGPoint?]
        var segments: [(Int, CGPoint, CGPoint)] {
            pixels.indices.dropFirst().compactMap { i in
                guard let a = pixels[i - 1], let b = pixels[i] else { return nil }
                return (i - 1, a, b)
            }
        }
    }
    let globe: Bool
    var lines = [Line]()
    var labels = [(String, CGPoint, CGRect)]()

    init(_ tracks: [Track], selected: Flight?, framing: MapFraming, camera: GlobeCamera) {
        let front = camera.front, right = camera.right, up = camera.up
        let radius = framing.radius * camera.zoom
        let center = CGPoint(x: (framing.size.width + framing.sidebar) / 2, y: framing.size.height / 2)
        self.init(tracks, selected: selected, size: framing.size) { sample in
            let p = sample.vector
            guard simd_dot(p, front) > 0 else { return nil }
            return CGPoint(x: center.x + radius * simd_dot(p, right),
                           y: center.y - radius * simd_dot(p, up))
        }
    }

    init(_ tracks: [Track], selected: Flight?, size: CGSize, viewport: MKMapRect) {
        let world = MKMapSize.world.width
        let sx = size.width / viewport.width, sy = size.height / viewport.height
        let midX = viewport.midX, top = viewport.minY
        self.init(tracks, selected: selected, size: size, wrapWidth: world * sx) { sample in
            let dx = (sample.map.x - midX).remainder(dividingBy: world)
            return CGPoint(x: size.width / 2 + dx * sx, y: (sample.map.y - top) * sy)
        }
    }

    init(
        _ tracks: [Track], selected: Flight?, size: CGSize, wrapWidth: CGFloat? = nil,
        project: (Track.Sample) -> CGPoint?
    ) {
        globe = wrapWidth == nil
        var airports = [String: CGPoint]()
        for t in tracks.sorted(by: { $0.flight.route != selected?.route && $1.flight.route == selected?.route }) {
            var pts = t.points.map(project)
            // Do not draw or hit-test a chord across the wrapped map seam.
            if let wrapWidth {
                for i in pts.indices.dropFirst() {
                    if let a = pts[i - 1], let b = pts[i], abs(a.x - b.x) > wrapWidth / 2 {
                        pts[i == pts.count - 1 ? i - 1 : i] = nil
                    }
                }
            }
            lines.append(Line(track: t, pixels: pts))
            airports[t.flight.dep] = pts[0]
            airports[t.flight.arr] = pts[pts.count - 1]
        }
        let priority = [selected?.dep, selected?.arr]
        let keys = airports.keys.sorted {
            (priority.contains($0) ? 0 : 1, $0) < (priority.contains($1) ? 0 : 1, $1)
        }
        for code in keys {
            guard let p = airports[code], CGRect(origin: .zero, size: size).contains(p) else { continue }
            let positions = [
                CGPoint(x: p.x - 19, y: p.y - 30), CGPoint(x: p.x - 19, y: p.y + 9),
                CGPoint(x: p.x + 9, y: p.y - 10), CGPoint(x: p.x - 47, y: p.y - 10),
            ]
            let box = positions.map { CGRect(origin: $0, size: CGSize(width: 38, height: 20)) }.first { rect in
                CGRect(origin: .zero, size: size).contains(rect)
                    && !labels.contains { $0.2.insetBy(dx: -3, dy: -3).intersects(rect) }
            }
            labels.append((code, p, box ?? .null))
        }
    }

    func hit(_ p: CGPoint, select: (Flight?, String?) -> Void) {
        #if os(iOS)
        let pinRadius: CGFloat = 14
        var best: CGFloat = 14
        #else
        let pinRadius: CGFloat = 6
        var best: CGFloat = 9
        #endif
        for (code, point, box) in labels where box.contains(p) || hypot(point.x - p.x, point.y - p.y) < pinRadius {
            select(nil, code)
            return
        }
        var chosen: Flight?
        for line in lines {
            for (_, a, b) in line.segments {
                let x = b.x - a.x
                let y = b.y - a.y
                let t = min(1, max(0, ((p.x - a.x) * x + (p.y - a.y) * y) / max(0.001, x * x + y * y)))
                let d = hypot(p.x - a.x - t * x, p.y - a.y - t * y)
                if d < best {
                    best = d
                    chosen = line.track.flight
                }
            }
        }
        select(chosen, nil)
    }

    func draw(_ ctx: inout GraphicsContext, selected: Flight?) {
        for line in lines {
            let t = line.track
            let active = selected?.route == t.flight.route
            let width: CGFloat = active ? 4 : 2.5
            var ink = ctx
            ink.opacity = selected == nil || active ? 1 : 0.32
            let pieces = line.segments
            func lane(_ offset: CGFloat) -> (path: Path, length: CGFloat) {
                var path = Path()
                var length: CGFloat = 0
                var previous = -2
                for (i, a, b) in pieces {
                    let dx = b.x - a.x
                    let dy = b.y - a.y
                    let distance = hypot(dx, dy)
                    guard distance > 0 else { continue }
                    let shift = CGAffineTransform(translationX: -dy * offset / distance, y: dx * offset / distance)
                    if i != previous + 1 { path.move(to: a.applying(shift)) }
                    let end = b.applying(shift)
                    let start = path.currentPoint!
                    length += hypot(end.x - start.x, end.y - start.y)
                    path.addLine(to: end)
                    previous = i
                }
                return (path, length)
            }
            let center = lane(0)
            guard center.length > 0 else { continue }
            ink.stroke(
                center.path, with: .color(.white.opacity(active ? 0.9 : 0.46)),
                style: StrokeStyle(lineWidth: width + 2, lineCap: .round, lineJoin: .round))
            let bands = t.pattern(length: center.length, globe: globe)
            let period = bands.reduce(0) { $0 + $1.size }
            let paired = t.colors.contains { $0.secondary != nil }
            let left = paired ? lane(-width / 4) : center
            let right = paired ? lane(width / 4) : center
            for (color, band) in zip(t.colors, bands) {
                func stroke(_ line: (path: Path, length: CGFloat), _ tint: Color, _ weight: CGFloat) {
                    // Normalize parallel strokes to the centerline so their color boundaries coincide.
                    let scale = line.length / center.length
                    let dash = bands.count == 1 ? [] : [band.size * scale, (period - band.size) * scale]
                    ink.stroke(
                        line.path, with: .color(tint),
                        style: StrokeStyle(
                            lineWidth: weight,
                            lineCap: dash.isEmpty ? .round : .butt, lineJoin: .round, dash: dash,
                            dashPhase: -band.offset * scale))
                }
                if let other = color.secondary {
                    stroke(left, color.primary, width / 2)
                    stroke(right, other, width / 2)
                } else {
                    stroke(center, color.primary, width)
                }
            }
        }
        for (code, p, rect) in labels.reversed() {
            let dot = Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
            ctx.fill(dot, with: .color(.white))
            ctx.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 1.5)
            guard !rect.isNull else { continue }
            let active = code == selected?.dep || code == selected?.arr
            ctx.fill(
                Path(roundedRect: rect, cornerRadius: 6),
                with: .color(active ? .blue : Color(red: 0.06, green: 0.13, blue: 0.21).opacity(0.9)))
            ctx.draw(
                Text(code).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundColor(.white),
                at: CGPoint(x: rect.midX, y: rect.midY))
        }
    }
}
