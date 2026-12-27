import XCTest
import simd
@testable import FlightCore

final class GeometryTests: XCTestCase {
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
