import SwiftUI
import MapKit

private extension Airport {
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

private final class MapCanvas: MKMapView {
    var pendingFit: ((MKMapView) -> Void)? {
        didSet { if pendingFit != nil { setNeedsLayout() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, bounds.width > 0, bounds.height > 0, let fit = pendingFit else { return }
        pendingFit = nil
        fit(self)
    }
}

private final class AirportPin: NSObject, MKAnnotation {
    let code: String
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let flights: [Flight]
    init(_ airport: Airport, flights: [Flight]) {
        code = airport.code
        coordinate = airport.coordinate
        title = airport.place + " · " + airport.code
        self.flights = flights
    }
}

private final class AirportDot: MKAnnotationView {
    private let label = UILabel()
    private let dot = UIView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 40, height: 34)
        centerOffset = CGPoint(x: 0, y: -10)
        dot.frame = CGRect(x: 15, y: 22, width: 10, height: 10)
        dot.layer.cornerRadius = 5
        dot.layer.borderWidth = 2
        dot.layer.borderColor = UIColor.white.cgColor
        dot.backgroundColor = UIColor(red: 0.025, green: 0.22, blue: 0.32, alpha: 1)
        dot.layer.shadowColor = UIColor.black.cgColor
        dot.layer.shadowOpacity = 0.45
        dot.layer.shadowRadius = 3
        dot.layer.shadowOffset = .zero
        addSubview(dot)
        label.frame = CGRect(x: 1, y: 0, width: 38, height: 18)
        label.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        label.backgroundColor = UIColor(red: 0.025, green: 0.08, blue: 0.16, alpha: 0.83)
        label.textColor = .white
        label.textAlignment = .center
        label.layer.cornerRadius = 6
        label.clipsToBounds = true
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        canShowCallout = false
    }

    required init?(coder: NSCoder) { fatalError("Use init(annotation:reuseIdentifier:)") }

    func configure(_ pin: AirportPin, featured: Bool) {
        annotation = pin
        label.text = pin.code
        displayPriority = featured ? .required : .defaultHigh
        accessibilityLabel = L("{0}，{1} 段航班", "\(pin.title ?? pin.code)", "\(pin.flights.count)")
        dot.backgroundColor = featured ? .systemOrange : UIColor(red: 0.025, green: 0.22, blue: 0.32, alpha: 1)
    }
}

private struct RouteLine {
    let group: FlightGroup
    let segments: [[CLLocationCoordinate2D]]
    let featured: Bool

    init?(group: FlightGroup, catalog: Catalog, focus: Flight?) {
        guard let first = group.flights.first else { return nil }
        self.group = group
        featured = focus?.route == first.route
        let direction = featured ? focus ?? first : first
        let codes = featured ? [direction.dep, direction.arr] : [direction.dep, direction.arr].sorted()
        guard let a = catalog.airports[codes[0]], let b = catalog.airports[codes[1]] else { return nil }
        var parts = [[CLLocationCoordinate2D]]()
        var current = [CLLocationCoordinate2D]()
        for point in RouteGeometry.arc(from: a, to: b) {
            if let last = current.last, abs(point.lon - last.longitude) > 180 {
                // Split at the date line. A segment from +179 to -179 would otherwise cross the whole map.
                let cut: Double = last.longitude > 0 ? 180 : -180
                let span = point.lon + 2 * cut - last.longitude
                let t = span == 0 ? 0 : (cut - last.longitude) / span
                let lat = last.latitude + (point.lat - last.latitude) * t
                current.append(.init(latitude: lat, longitude: cut))
                parts.append(current)
                current = [.init(latitude: lat, longitude: -cut)]
            }
            current.append(.init(latitude: point.lat, longitude: point.lon))
        }
        if current.count > 1 { parts.append(current) }
        segments = parts
    }
}

struct RouteMap: UIViewRepresentable {
    let book: FlightBook
    let catalog: Catalog
    let theme: MapTheme
    let hidden: Set<String>
    let focus: FlightNavigation.Focus?
    let reduced: Bool
    let onSelect: ([Flight], String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MapCanvas()
        map.delegate = context.coordinator
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsScale = false
        map.setRegion(MKCoordinateRegion(center: .init(latitude: 34, longitude: 108),
                                        span: .init(latitudeDelta: 32, longitudeDelta: 42)), animated: false)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hitRoute(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) { context.coordinator.update(map, from: self) }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        coordinator.stop()
        (map as? MapCanvas)?.pendingFit = nil
        map.delegate = nil
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private struct Stroke {
            let color: UIColor
            let width: CGFloat
            var dash: [NSNumber]?
            var phase: CGFloat = 0
        }

        private var strokes: [ObjectIdentifier: Stroke] = [:]
        private var routes: [RouteLine] = []
        private var previous: RouteMap?
        private var flyover: DispatchWorkItem?
        private var plane: UIImageView?
        private var initialFit = true

        func update(_ map: MKMapView, from input: RouteMap) {
            let old = previous
            previous = input
            if old?.theme != input.theme {
                map.overrideUserInterfaceStyle = input.theme == .streets ? .unspecified : .dark
                if input.theme == .satellite {
                    let hybrid = MKHybridMapConfiguration(elevationStyle: .flat)
                    hybrid.pointOfInterestFilter = .excludingAll
                    map.preferredConfiguration = hybrid
                } else {
                    let standard = MKStandardMapConfiguration(elevationStyle: .flat,
                                                              emphasisStyle: input.theme == .dark ? .muted : .default)
                    standard.pointOfInterestFilter = .excludingAll
                    map.preferredConfiguration = standard
                }
            }
            if input.reduced { stop() }
            let changedFocus = old?.focus != input.focus
            guard old?.book != input.book || old?.hidden != input.hidden || changedFocus || old?.theme != input.theme else { return }
            stop()
            let visible = input.book.flights.filter { !input.hidden.contains($0.airline) }
            let selected = visible.first { $0.id == input.focus?.flight.id }
            routes = FlightGroup.ranked(visible, by: \.route)
                .compactMap { RouteLine(group: $0, catalog: input.catalog, focus: selected) }
                .sorted { !$0.featured && $1.featured }
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.compactMap { $0 as? AirportPin })
            strokes.removeAll(keepingCapacity: true)
            var visits: [String: [Flight]] = [:]
            for flight in visible {
                visits[flight.dep, default: []].append(flight)
                visits[flight.arr, default: []].append(flight)
            }
            let pins = visits.compactMap { code, flights in
                input.catalog.airports[code].map { AirportPin($0, flights: flights) }
            }
            map.addAnnotations(pins)
            for route in routes { add(route, to: map, catalog: input.catalog) }
            if routes.isEmpty {
                (map as? MapCanvas)?.pendingFit = nil
                initialFit = true
                return
            }
            let highlight = routes.first(where: \.featured)
            let focusRoute = changedFocus && highlight != nil
            if initialFit || focusRoute || old?.hidden != input.hidden || old?.book.flights != input.book.flights {
                let bounds = highlight.map { [$0] } ?? routes
                let animate = !initialFit && !input.reduced && map.window != nil
                initialFit = false
                // SwiftUI may update a tab before assigning its final size or attaching a window.
                (map as? MapCanvas)?.pendingFit = { [weak self] view in
                    guard let self else { return }
                    self.fit(bounds, in: view, animated: animate)
                    if self.previous?.reduced == false, let flight = bounds.first {
                        self.scheduleFlyover(flight, in: view, animated: animate)
                    }
                }
            }
        }

        private func add(_ route: RouteLine, to map: MKMapView, catalog: Catalog) {
            let airlines = FlightGroup.ranked(route.group.flights, by: \.airline)
            let width: CGFloat = route.featured ? 4.6 : 2.6
            for part in route.segments {
                func paint(_ style: Stroke) {
                    let line = MKPolyline(coordinates: part, count: part.count)
                    strokes[ObjectIdentifier(line)] = style
                    map.addOverlay(line, level: .aboveRoads)
                }
                paint(Stroke(color: .black.withAlphaComponent(0.36), width: width + 2.8))
                let length = max(48, CGFloat(airlines.count) * 16)
                var offset: CGFloat = 0
                for group in airlines {
                    let carrier = catalog.carrier(group.id)
                    let segment = length * CGFloat(group.count) / CGFloat(route.group.count)
                    let dash = airlines.count > 1 ? [NSNumber(value: Double(segment)), NSNumber(value: Double(length - segment))] : nil
                    paint(Stroke(color: UIColor(carrier.tint), width: width, dash: dash, phase: -offset))
                    if carrier.color2 != nil {
                        paint(Stroke(color: UIColor(carrier.second), width: width * 0.48, dash: dash, phase: -offset))
                    }
                    offset += segment
                }
            }
        }

        private func fit(_ lines: [RouteLine], in map: MKMapView, animated: Bool) {
            let points = lines.flatMap { $0.segments.flatMap { $0.map(MKMapPoint.init) } }
            guard let x = RouteGeometry.interval(points.map(\.x), period: MKMapSize.world.width),
                  let low = points.map(\.y).min(), let high = points.map(\.y).max() else { return }
            var rect = MKMapRect(x: x.lowerBound, y: low, width: x.upperBound - x.lowerBound, height: high - low)
            rect = rect.insetBy(dx: -max(6000, rect.width * 0.08), dy: -max(6000, rect.height * 0.08))
            let compact = map.bounds.height < 460
            let padding = UIEdgeInsets(top: compact ? 60 : 116, left: 38, bottom: compact ? 80 : 130, right: 38)
            map.setVisibleMapRect(rect, edgePadding: padding, animated: animated)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline, let style = strokes[ObjectIdentifier(line)] else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.lineWidth = style.width
            renderer.lineCap = .round
            renderer.lineJoin = .round
            renderer.strokeColor = style.color
            renderer.lineDashPattern = style.dash
            renderer.lineDashPhase = style.phase
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? AirportPin else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "airport") as? AirportDot
                ?? AirportDot(annotation: pin, reuseIdentifier: "airport")
            let flight = previous?.focus?.flight
            view.configure(pin, featured: pin.code == flight?.dep || pin.code == flight?.arr)
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let pin = view.annotation as? AirportPin else { return }
            mapView.deselectAnnotation(pin, animated: false)
            previous?.onSelect(pin.flights, pin.title ?? pin.code)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var node = touch.view
            while let current = node {
                if current is MKAnnotationView || current is UIControl { return false }
                node = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func hitRoute(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MKMapView, gesture.state == .ended else { return }
            let tap = gesture.location(in: map)
            var hit: FlightGroup?, nearest: CGFloat = 15
            for line in routes {
                for part in line.segments {
                    let points = part.map { map.convert($0, toPointTo: map) }
                    for (a,b) in zip(points, points.dropFirst()) {
                        let x = b.x - a.x, y = b.y - a.y
                        guard abs(x) < map.bounds.width * 0.75 else { continue }
                        let fraction = min(1, max(0, ((tap.x - a.x) * x + (tap.y - a.y) * y) / max(x*x + y*y, 0.001)))
                        let distance = hypot(tap.x - a.x - fraction*x, tap.y - a.y - fraction*y)
                        if distance < nearest { nearest = distance; hit = line.group }
                    }
                }
            }
            if let hit { previous?.onSelect(hit.flights, hit.id) }
        }

        func stop() {
            flyover?.cancel()
            flyover = nil
            plane?.layer.removeAllAnimations()
            plane?.removeFromSuperview()
            plane = nil
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            if plane != nil || !animated && mapView.isMultipleTouchEnabled && mapView.subviews.contains(where: {
                $0.gestureRecognizers?.contains { $0.state == .began || $0.state == .changed } == true
            }) { stop() }
        }

        private func scheduleFlyover(_ line: RouteLine, in map: MKMapView, animated: Bool) {
            let task = DispatchWorkItem { [weak self, weak map] in
                guard let self, let map, map.window != nil, self.previous?.reduced == false else { return }
                let points = line.segments.flatMap { $0 }.map { map.convert($0, toPointTo: map) }
                guard let start = points.first, let end = points.last, hypot(end.x - start.x, end.y - start.y) > 46,
                      !zip(points, points.dropFirst()).contains(where: { abs($0.x - $1.x) > map.bounds.width * 0.8 }) else { return }
                let path = CGMutablePath()
                path.move(to: start)
                for point in points.dropFirst() { path.addLine(to: point) }
                let icon = UIImageView(image: UIImage(systemName: "airplane"))
                icon.contentMode = .scaleAspectFit
                icon.isUserInteractionEnabled = false
                icon.frame.size = CGSize(width: 24, height: 24)
                icon.tintColor = .white
                icon.layer.shadowColor = UIColor.black.cgColor
                icon.layer.shadowOpacity = 0.9
                icon.layer.shadowRadius = 4
                icon.layer.shadowOffset = .zero
                icon.center = end
                map.addSubview(icon)
                self.plane = icon
                let travel = CAKeyframeAnimation(keyPath: "position")
                travel.path = path
                travel.rotationMode = .rotateAuto
                travel.calculationMode = .paced
                travel.duration = 2.6
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 1, 1, 0]
                fade.keyTimes = [0, 0.10, 0.88, 1]
                fade.duration = travel.duration
                let group = CAAnimationGroup()
                group.animations = [travel, fade]
                group.duration = travel.duration
                icon.layer.opacity = 0
                icon.layer.add(group, forKey: "flyover")
                DispatchQueue.main.asyncAfter(deadline: .now() + group.duration) { [weak self, weak icon] in
                    if self?.plane === icon { self?.stop() }
                }
            }
            flyover = task
            DispatchQueue.main.asyncAfter(deadline: .now() + (animated ? 0.85 : 0.45), execute: task)
        }
    }
}
