import Foundation
import simd

enum RouteGeometry {
    struct CarrierBand {
        let code: String
        let dash: [CGFloat]
        let phase: CGFloat
    }

    // A solid base covers the entire path even if MapKit clips or rounds dash
    // phases differently between tiles. Each subsequent carrier paints its share.
    static func carrierBands(_ flights: [Flight], globe: Bool) -> [CarrierBand] {
        let groups = FlightGroup.ranked(flights, by: \.airline)
        let period = globe ? max(44, CGFloat(groups.count) * 17) : max(48, CGFloat(groups.count) * 16)
        var count = 0
        return groups.map { group in
            let start = period * CGFloat(count) / CGFloat(flights.count)
            count += group.count
            let end = period * CGFloat(count) / CGFloat(flights.count)
            let length = end - start
            return CarrierBand(code: group.id, dash: start == 0 ? [] : [length, period - length],
                               phase: start == 0 ? 0 : period - start)
        }
    }

    /// Return the shortest repeating interval, e.g. Tokyo to California should span the Pacific.
    static func interval(_ points: [Double], period: Double) -> ClosedRange<Double>? {
        let ordered = points.sorted()
        guard let first = ordered.first, let last = ordered.last else { return nil }
        var gap = first + period - last, interval = first...last
        for (a, b) in zip(ordered, ordered.dropFirst()) where b - a > gap {
            gap = b - a
            interval = b...(a + period)
        }
        return interval
    }

    /// Use great-circle interpolation, with a small cartographic bow for regional connections.
    static func arc(from a: Airport, to b: Airport) -> [(lat: Double, lon: Double)] {
        let rad = Double.pi / 180
        let latA = a.lat * rad, latB = b.lat * rad, lonA = a.lon * rad, lonB = b.lon * rad
        let dot = sin(latA) * sin(latB) + cos(latA) * cos(latB) * cos(lonB - lonA)
        let angle = acos(max(-1, min(1, dot)))
        if abs(sin(angle)) < 0.000001 { return [(a.lat, a.lon), (b.lat, b.lon)] }
        let count = max(32, Int(angle * 65))
        let diff = atan2(sin(lonB - lonA), cos(lonB - lonA))
        let midCos = max(0.1, cos((latA + latB) / 2))
        let bow = 0.09 * max(0, 1 - angle / 0.65)
        return (0...count).map { i in
            if i == 0 { return (a.lat, a.lon) }
            if i == count { return (b.lat, b.lon) }
            let t = Double(i) / Double(count)
            let u = sin(angle * (1 - t)) / sin(angle), v = sin(angle * t) / sin(angle)
            let x = u * cos(latA) * cos(lonA) + v * cos(latB) * cos(lonB)
            let y = u * cos(latA) * sin(lonA) + v * cos(latB) * sin(lonB)
            let z = u * sin(latA) + v * sin(latB)
            let amount = bow * 4 * t * (1 - t)
            let lat = atan2(z, hypot(x,y)) + diff * midCos * amount
            let lon = atan2(y,x) - (latB - latA) / midCos * amount
            return (max(-85, min(85, lat / rad)), atan2(sin(lon), cos(lon)) / rad)
        }
    }
}

/// Orthographic globe. The shader and the native overlay use the same orthonormal basis.
struct GlobeCamera {
    typealias Vector = SIMD3<Double>
    var longitude = 108.0
    var latitude = 31.0
    var zoom = 1.0

    static func phoneRadius(_ size: CGSize) -> Double {
        min(size.width, size.height) * 0.445
    }

    // Match local Mercator scale to the globe at the center of the screen.
    static func mapUnitsPerPoint(latitude: Double, radius: Double, world: Double) -> Double {
        // A degree of longitude spans fewer screen points on the globe at high latitudes.
        world / (2 * .pi * radius * cos(latitude * .pi / 180))
    }

    static func vector(_ latitude: Double, _ longitude: Double) -> Vector {
        let lat = latitude * .pi / 180, lon = longitude * .pi / 180
        return Vector(cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat))
    }

    var front: Vector { Self.vector(latitude, longitude) }
    var right: Vector { Self.vector(0, longitude + 90) }
    var up: Vector { simd_cross(front, right) }

    static func fit(_ points: [Vector], aspect: Double, focused: Bool = false) -> Self {
        guard let first = points.first else { return Self() }
        var sum = points.reduce(.zero, +)
        if simd_length(sum) < 1e-6 { sum = first }
        var center = simd_normalize(sum)
        // Move towards the most distant endpoint to keep long Pacific routes in view.
        var best = center, score = -2.0
        for step in 1...36 {
            guard let far = points.min(by: { simd_dot(center, $0) < simd_dot(center, $1) }) else { break }
            let distance = simd_dot(center, far)
            if distance > score { best = center; score = distance }
            let next = center + far * (0.7 / Double(step))
            if simd_length(next) > 1e-6 { center = simd_normalize(next) }
        }
        var camera = Self(longitude: atan2(best.y, best.x) * 180 / .pi,
                          latitude: asin(max(-1, min(1, best.z))) * 180 / .pi)
        if score > 0 {
            let x = camera.right, y = camera.up
            let fraction = points.reduce(0.01) { max($0, abs(simd_dot(x, $1)) / max(1, aspect),
                                                    abs(simd_dot(y, $1)) / max(1, 1 / aspect)) }
            // Keep the horizon visible on intercontinental overviews. Leave room for the
            // bottom controls in portrait, and allow a closer view of a selected route.
            let maximum = score < 0.55 ? 1.06 : (focused ? 18.0 : 6.0)
            camera.zoom = min(maximum, max(1, (aspect < 1 ? 0.63 : 0.69) / fraction))
        }
        return camera
    }

    func toward(_ end: Self, at t: Double) -> Self {
        let angle = (end.longitude - longitude) * .pi / 180
        let delta = atan2(sin(angle),cos(angle)) * 180 / .pi
        return Self(longitude: longitude + delta * t, latitude: latitude + (end.latitude - latitude) * t,
                    zoom: exp(log(zoom) + (log(end.zoom) - log(zoom)) * t))
    }
}

struct RouteLights {
    let reverse: [Bool]
    let travel = 2.25
    let gap = 0.42
    let focus = 0.38
    var duration: Double { focus + travel + Double(max(0, reverse.count - 1)) * gap }

    // Only sample flights currently in transit, even for frequently flown routes.
    func positions(at elapsed: Double) -> [(head: Double, direction: Double)] {
        guard elapsed.isFinite, elapsed >= 0 else { return [] }
        let t = elapsed.truncatingRemainder(dividingBy: duration) - focus
        guard t >= 0 else { return [] }
        let first = max(0, Int(ceil((t - travel) / gap)))
        let end = min(reverse.count, Int(t / gap) + 1)
        guard first < end else { return [] }
        return (first..<end).map { i in
            let u = min(1, max(0, (t - Double(i) * gap) / travel))
            return reverse[i] ? (1 - u, -1) : (u, 1)
        }
    }
}

// Use the window's available space so a split window and the cover display
// can use the phone UI without relying on a device model or pixel density.
struct FlightWorkspace: Equatable {
    let sidebar: CGFloat
    var wide: Bool { sidebar > 0 }

    init(width: CGFloat, regular: Bool, accessibility: Bool = false) {
        sidebar = regular && !accessibility && width >= 640
            ? min(336, max(260, (width * 0.38).rounded())) : 0
    }
}

// Both the Mac pointer and iPad touch handle measure downward travel
// from the top of a fixed, bottom-anchored panel.
struct FlightPanelTravel {
    let height: CGFloat
    let compact: CGFloat
    var range: CGFloat { max(0, height - compact) }

    func distance(collapsed: Bool, translation: CGFloat) -> CGFloat {
        min(range, max(0, (collapsed ? range : 0) + translation))
    }

    func settled(collapsed: Bool, translation: CGFloat, tapped: Bool) -> Bool {
        if tapped { return !collapsed }
        guard abs(translation) > min(120, range * 0.25) else { return collapsed }
        return translation > 0
    }
}
