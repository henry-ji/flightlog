import Foundation

@main enum RoutesTest {
    static func main() throws {
        let framing = MapFraming(size: CGSize(width: 1300, height: 800), sidebar: 340)
        let original = framing.rect(for: GlobeCamera())
        for end in [1.3, 1 / 1.3] {
            let zoom = LinearZoom(start: 1, end: end)
            for step in 0...10 {
                let t = Double(step) / 10
                let scale = zoom.scale(at: t)
                precondition(abs(scale - ((1 - t) + end * t)) < 1e-10)
                let rect = framing.zoomed(original, by: scale)
                let camera = framing.globe(for: rect)
                precondition(abs(camera.longitude - GlobeCamera().longitude) < 1e-6)
                precondition(abs(camera.latitude - GlobeCamera().latitude) < 1e-6)
                precondition(abs(camera.zoom - scale) < 1e-6)
            }
        }
        for longitude in [121.5, -179.9, 540.1] {
            let camera = GlobeCamera(longitude: longitude, latitude: 31.2, zoom: 4.5)
            let restored = framing.globe(for: framing.rect(for: camera))
            precondition(abs((restored.longitude - longitude).remainder(dividingBy: 360)) < 1e-6)
            precondition(abs(restored.latitude - camera.latitude) < 1e-6)
            precondition(abs(restored.zoom - camera.zoom) < 1e-6)
        }
        let catalog = try JSONDecoder().decode(
            Catalog.self, from: Data(contentsOf: URL(fileURLWithPath: "ios/FlightLog/Catalog.json")))
        var outbound = Flight()
        outbound.dep = "PEK"
        outbound.arr = "SHA"
        outbound.airline = "CA"
        outbound.date = "2025-03-01"
        var inbound = Flight()
        inbound.dep = "SHA"
        inbound.arr = "PEK"
        inbound.airline = "MU"
        inbound.date = "2025-03-02"
        // The panel clips its own content, never the camera. Exercise portrait,
        // landscape and split-window projection at the shared panel widths.
        for size in [CGSize(width: 640, height: 720), CGSize(width: 768, height: 1024),
                     CGSize(width: 1194, height: 834), CGSize(width: 1366, height: 1024)] {
            let inset = FlightWorkspace(width: size.width, regular: true).sidebar + 16
            let layout = MapFraming(size: size, sidebar: inset)
            let sample = GlobeCamera(longitude: 121.5, latitude: 31.2, zoom: 2.5)
            let rect = layout.rect(for: sample)
            let anchor = (size.width + inset) / 2
            let center = layout.globe(for: layout.zoomed(rect, by: 1.3))
            precondition(abs(center.longitude - sample.longitude) < 1e-6)
            precondition(abs(center.latitude - sample.latitude) < 1e-6)
            precondition(abs(center.zoom - 3.25) < 1e-6)
            precondition(anchor - layout.radius > inset && anchor + layout.radius < size.width)
        }
        let routes = Track.make([inbound, outbound], catalog)
        precondition(routes.count == 1 && routes[0].colors.count == 2)
        precondition(routes[0].flight.id == inbound.id)
        // Every sample, not just the camera, must follow the same linear zoom.
        let anchor = CGPoint(x: (framing.size.width + framing.sidebar) / 2, y: framing.size.height / 2)
        func checkZoom(_ project: (Double) -> Projected) {
            let startPixels = project(1).lines[0].pixels
            for end in [1.3, 1 / 1.3] {
                for step in 0...60 {
                    let scale = LinearZoom(start: 1, end: end).scale(at: Double(step) / 60)
                    let frame = project(scale)
                    for (a, b) in zip(startPixels, frame.lines[0].pixels) {
                        guard let a, let b else { preconditionFailure("Missing route sample") }
                        precondition(abs(b.x - anchor.x - (a.x - anchor.x) * scale) < 1e-7)
                        precondition(abs(b.y - anchor.y - (a.y - anchor.y) * scale) < 1e-7)
                    }
                }
            }
        }
        checkZoom { Projected(routes, selected: nil, size: framing.size, viewport: framing.zoomed(original, by: $0)) }
        for initial in [1.0, 4.0, 30.0] {
            checkZoom { Projected(routes, selected: inbound, framing: framing, camera: GlobeCamera(zoom: initial * $0)) }
        }
        var third = outbound
        third.id = "third"
        third.date = "2025-03-03"
        let mixed = Track.make([third, outbound, inbound], catalog)[0]
        precondition(mixed.colors.map(\.count) == [2, 1])
        for (length, globe, period) in [
            (440.0, true, 44.0), (340.0, false, 34.0), (20.0, true, 20.0), (360.0, false, 34.0),
        ] {
            let bands = mixed.pattern(length: length, globe: globe)
            precondition(bands[0].offset == 0 && bands[1].offset == bands[0].size)
            precondition(abs(bands[0].size - 2 * bands[1].size) < 0.001)
            precondition(abs(bands[1].offset + bands[1].size - period) < 0.001)
        }
        precondition(Track.make([third, outbound], catalog)[0].colors.count == 1)
        let lights = mixed.lights
        precondition(lights.reverse == [false, true, false])
        precondition(lights.positions(at: 0).isEmpty)
        let moving = lights.positions(at: 1.4)
        precondition(moving.map(\.direction) == [1, -1, 1])
        precondition(moving[0].head > moving[2].head)
        precondition(lights.positions(at: 1.5)[1].head < moving[1].head)
        precondition(lights.positions(at: lights.duration).isEmpty)
        for cycle in [1, 2, 1000] {
            let repeated = lights.positions(at: Double(cycle) * lights.duration + 1.4)
            precondition(repeated.map(\.direction) == moving.map(\.direction))
            precondition(zip(repeated, moving).allSatisfy { abs($0.head - $1.head) < 1e-9 })
        }
        let map = Projected(routes, selected: nil, size: CGSize(width: 600, height: 600)) { sample in
            CGPoint(x: (sample.lon - 110) * 40, y: (43 - sample.lat) * 40)
        }
        let pixels = map.lines[0].pixels
        map.hit(pixels[0]!) { f, code in precondition(f == nil && code == "SHA") }
        map.hit(pixels[pixels.count / 2]!) { f, code in precondition(f == inbound && code == nil) }
        map.hit(.zero) { f, code in precondition(f == nil && code == nil) }
        let wrapped = Projected(routes, selected: nil, size: CGSize(width: 600, height: 600), wrapWidth: 600) {
            sample in
            CGPoint(x: sample.lat > 35 ? 590 : 10, y: 300)
        }
        wrapped.hit(CGPoint(x: 300, y: 300)) { flight, code in precondition(flight == nil && code == nil) }
        let hidden = Projected(routes, selected: nil, size: CGSize(width: 600, height: 600)) { _ in nil }
        precondition(hidden.lines[0].segments.isEmpty && hidden.labels.isEmpty)
        if let file = CommandLine.arguments.dropFirst().first {
            let data = try Data(contentsOf: URL(fileURLWithPath: file))
            let book = try JSONDecoder().decode(FlightBook.self, from: data)
            try book.validate()
            let restored = try JSONDecoder().decode(FlightBook.self, from: book.exported())
            precondition(restored.flights == book.flights && restored.deleted == book.deleted)
        }
        print("Route and selection checks passed")
    }
}
