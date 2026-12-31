import XCTest
import simd
@testable import FlightCore

final class GeometryTests: XCTestCase {
    func testContinuousCarrierBands() {
        for globe in [true, false] {
            for codes in [["CA"], ["CA", "MU"], ["MU", "CA", "MU", "NZ", "CA", "MU"], ["A", "B", "C", "D"]] {
                let flights = codes.map { code -> Flight in
                    var flight = Flight()
                    flight.airline = code
                    return flight
                }
                let bands = RouteGeometry.carrierBands(flights, globe: globe)
                XCTAssertEqual(bands.count, Set(codes).count)
                XCTAssertTrue(bands.first?.dash.isEmpty == true)
                var start = Double(codes.filter { $0 == bands.first?.code }.count) / Double(codes.count)
                for band in bands.dropFirst() {
                    let period = band.dash.reduce(0, +)
                    let share = Double(codes.filter { $0 == band.code }.count) / Double(codes.count)
                    XCTAssertEqual(1 - band.phase / period, start, accuracy: 1e-8)
                    XCTAssertEqual(band.dash[0] / period, share, accuracy: 1e-8)
                    start += share
                }
                XCTAssertEqual(start, 1, accuracy: 1e-8)
            }
        }
    }

    func testMapScaleMatchesGlobeAtCenter() {
        let size = CGSize(width: 430, height: 932)
        let world = 268435456.0
        for latitude in [0.0, 31.2, -60.0, 80.0] {
            let camera = GlobeCamera(longitude: 179.999, latitude: latitude, zoom: 6)
            let offset = 0.002
            let east = GlobeCamera.vector(latitude, camera.longitude + offset - 360)
            let pixels = simd_dot(east, camera.right) * GlobeCamera.phoneRadius(size) * camera.zoom
            let units = GlobeCamera.mapUnitsPerPoint(latitude: latitude, radius: GlobeCamera.phoneRadius(size) * camera.zoom, world: world)
            XCTAssertEqual(pixels * units, world * offset / 360, accuracy: 0.0001)
        }
    }

    func testPacificCrossing() {
        let east = Airport(code: "NAN", name: "Nadi", city: "", country: "", lat: -17.76, lon: 177.44, tz: .hours(12))
        let west = Airport(code: "APW", name: "Apia", city: "", country: "", lat: -13.83, lon: -172, tz: .hours(13))
        let arc = RouteGeometry.arc(from: east, to: west)
        XCTAssertEqual(arc.first?.lon, east.lon)
        XCTAssertEqual(arc.last?.lon, west.lon)
        XCTAssertTrue(arc.allSatisfy { abs($0.lon) > 170 && $0.lat.isFinite })
        let span = RouteGeometry.interval(arc.map(\.lon), period: 360)!
        XCTAssertLessThan(span.upperBound - span.lowerBound, 11)
        let camera = GlobeCamera.fit(arc.map { GlobeCamera.vector($0.lat, $0.lon) }, aspect: 0.5)
        XCTAssertGreaterThan(abs(camera.longitude), 170)
        let from = GlobeCamera(longitude: 179, latitude: 12, zoom: 1)
        let to = GlobeCamera(longitude: -179, latitude: 6, zoom: 4)
        let half = from.toward(to, at: 0.5)
        XCTAssertEqual(half.longitude, 180, accuracy: 1e-6)
        XCTAssertEqual(half.zoom, 2, accuracy: 1e-6)
    }

    func testProjectionFitsTallAndWideScreens() {
        let points = [(40.08,116.58), (40.64,-73.78), (1.36,103.99), (35.77,140.39)].map(GlobeCamera.vector)
        for aspect in [0.47, 0.75, 1.3, 2.1] {
            let camera = GlobeCamera.fit(points, aspect: aspect)
            XCTAssertEqual(simd_dot(camera.front,camera.right), 0, accuracy: 1e-9)
            XCTAssertEqual(simd_dot(camera.front,camera.up), 0, accuracy: 1e-9)
            for point in points {
                XCTAssertGreaterThan(simd_dot(point, camera.front), 0)
                let x = abs(simd_dot(point, camera.right)) * camera.zoom * 0.445 / max(1, aspect)
                let y = abs(simd_dot(point, camera.up)) * camera.zoom * 0.445 / max(1, 1 / aspect)
                XCTAssertLessThan(x, 0.5)
                XCTAssertLessThan(y, 0.5)
            }
        }
    }

    func testCloseAndOppositeAirportsStayFinite() {
        let a = GlobeCamera.vector(23.5, 102)
        let b = GlobeCamera.vector(23.6, 102.4)
        XCTAssertGreaterThan(GlobeCamera.fit([a,b], aspect: 0.5, focused: true).zoom,
                             GlobeCamera.fit([a,b], aspect: 0.5).zoom)
        for points in [[], [a], [a, -a], [a, a, b]] {
            let camera = GlobeCamera.fit(points, aspect: 1)
            XCTAssertTrue(camera.zoom.isFinite && camera.longitude.isFinite && camera.latitude.isFinite)
        }
    }
}

extension GeometryTests {
    func testWorkspaceFollowsWindow() {
        XCTAssertFalse(FlightWorkspace(width: 960, regular: false).wide)
        XCTAssertFalse(FlightWorkspace(width: 639, regular: true).wide)
        XCTAssertFalse(FlightWorkspace(width: 1366, regular: true, accessibility: true).wide)
        for width in [640, 700, 768, 834, 1024, 1079, 1080, 1366] {
            let layout = FlightWorkspace(width: CGFloat(width), regular: true)
            XCTAssertTrue(layout.wide)
            XCTAssertTrue((260...336).contains(layout.sidebar))
            XCTAssertGreaterThanOrEqual(CGFloat(width) - layout.sidebar - 24, 356)
        }
    }

    func testPanelStopsAndSnap() {
        for compact: CGFloat in [68, 84] {
            let panel = FlightPanelTravel(height: 784, compact: compact)
            XCTAssertEqual(panel.distance(collapsed: false, translation: -40), 0)
            XCTAssertEqual(panel.distance(collapsed: false, translation: 170), 170)
            XCTAssertEqual(panel.distance(collapsed: true, translation: 40), panel.range)
            XCTAssertEqual(panel.distance(collapsed: true, translation: -54), panel.range - 54)
            XCTAssertEqual(panel.distance(collapsed: true, translation: -900), 0)
            for collapsed in [false, true] {
                XCTAssertEqual(panel.settled(collapsed: collapsed, translation: 0, tapped: true), !collapsed)
                XCTAssertEqual(panel.settled(collapsed: collapsed, translation: 70, tapped: false), collapsed)
                XCTAssertTrue(panel.settled(collapsed: collapsed, translation: 125, tapped: false))
                XCTAssertFalse(panel.settled(collapsed: collapsed, translation: -125, tapped: false))
            }
        }
        let short = FlightPanelTravel(height: 384, compact: 84)
        XCTAssertTrue(short.settled(collapsed: false, translation: 76, tapped: false))
        XCTAssertFalse(short.settled(collapsed: false, translation: 74, tapped: false))
    }
}
