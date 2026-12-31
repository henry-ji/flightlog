import MetalKit
import SwiftUI
import simd

// Compile the shader and load the geographic texture once, off the main thread.
struct EarthResources {
    let pipeline: MTLRenderPipelineState
    let texture: MTLTexture

    static let shared = Task.detached(priority: .userInitiated) { () throws -> Self in
        guard let device = MTLCreateSystemDefaultDevice(),
              let url = Bundle.main.url(forResource: "Globe.metal", withExtension: "txt"),
              let land = Bundle.main.url(forResource: "LandMask", withExtension: "png") else {
            throw FlightError(L("设备不支持离线地球"))
        }
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        let format = MTLRenderPipelineDescriptor()
        format.vertexFunction = library.makeFunction(name: "vertexGlobe")
        format.fragmentFunction = library.makeFunction(name: "nightSky")
        format.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: format)
        let texture = try MTKTextureLoader(device: device).newTexture(URL: land, options: [
            .SRGB: false, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft
        ])
        return Self(pipeline: pipeline, texture: texture)
    }
}

/// A static Metal background between gestures. Flight artwork and touch targets stay native UIKit.
final class EarthSurface: MTKView {
    private struct Uniforms {
        let viewport, right, up, front, quality: SIMD4<Float>
    }
    private var resources: EarthResources?
    private var queue: MTLCommandQueue?
    private var camera = GlobeCamera()
    private var radius: CGFloat = 0
    var daylight = false
    private var interactive = false

    #if os(macOS)
    private var renderedBounds = CGSize.zero

    override func layout() {
        super.layout()
        if bounds.size != renderedBounds { refreshSurface() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshSurface()
    }

    // SwiftUI may supply the camera before AppKit attaches or sizes the view.
    func refreshSurface() {
        guard window != nil, resources != nil, !bounds.isEmpty, radius > 0 else { return }
        update(camera: camera, radius: radius, interactive: interactive)
        draw()
    }
    #endif

    func update(camera: GlobeCamera, radius: CGFloat, interactive: Bool) {
        self.camera = camera
        self.radius = radius
        self.interactive = interactive
        // Zoomed in, the costly terrain shader fills the viewport. Render only its
        // background at a lower scale in motion; UIKit routes and labels stay sharp.
        #if os(macOS)
        guard !bounds.isEmpty else { return }
        let native = window?.backingScaleFactor ?? 2
        #else
        let native = max(1, traitCollection.displayScale)
        #endif
        let scale = interactive ? min(native, camera.zoom >= 4 ? 1 : 1.5) : native
        let size = CGSize(width: ceil(bounds.width * scale), height: ceil(bounds.height * scale))
        if drawableSize != size { drawableSize = size }
        #if os(macOS)
        needsDisplay = true
        #else
        setNeedsDisplay()
        #endif
    }

    func prepare(_ resources: EarthResources) throws {
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = false
        presentsWithTransaction = true
        #if os(iOS)
        isUserInteractionEnabled = false
        #endif
        colorPixelFormat = .bgra8Unorm
        device = resources.pipeline.device
        queue = device?.makeCommandQueue()
        guard queue != nil else { throw FlightError(L("无法创建地球渲染队列")) }
        self.resources = resources
    }

    override func draw(_ rect: CGRect) {
        guard radius > 0, bounds.width > 0, let resources, let buffer = queue?.makeCommandBuffer(),
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let scale = drawableSize.width / bounds.width
        func packed(_ value: SIMD3<Double>) -> SIMD4<Float> { SIMD4(SIMD3<Float>(value), 0) }
        var params = Uniforms(viewport: SIMD4(Float(drawableSize.width), Float(drawableSize.height),
                                              Float(radius * scale), Float(scale)),
                              right: packed(camera.right), up: packed(camera.up), front: packed(camera.front),
                              quality: SIMD4(interactive ? 0 : 1, daylight ? 1 : 0, 0, 0))
        encoder.setRenderPipelineState(resources.pipeline)
        encoder.setFragmentBytes(&params, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(resources.texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        // Present with the UIKit overlay's Core Animation transaction. Queuing a separate
        // command-buffer presentation can show a stale planet below the newest flight paths.
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
        #if os(macOS)
        renderedBounds = bounds.size
        #endif
    }
}

struct GlowPainter {
    let lights: RouteLights
    let pixels: [CGPoint?]

    func point(at fraction: Double) -> CGPoint? {
        guard pixels.count > 1, (0...1).contains(fraction) else { return nil }
        let cursor = fraction * Double(pixels.count - 1)
        let i = min(Int(cursor), pixels.count - 2)
        guard let a = pixels[i], let b = pixels[i + 1] else { return nil }
        let u = cursor - Double(i)
        return CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
    }

    func glow(_ ctx: inout GraphicsContext, elapsed: Double) {
        for (head, direction) in lights.positions(at: elapsed) {
            guard let p = point(at: head) else { continue }
            var light = ctx
            light.opacity = min(1, min(head, 1 - head) * 20)
            // Limit the luminous tail on long tracks and follow the projected curve.
            let available = direction > 0 ? head : 1 - head
            let probe = min(available, 0.01)
            let q = point(at: head - direction * probe) ?? p
            let length = min(available, 0.105, 46 * probe / max(0.001, hypot(p.x - q.x, p.y - q.y)))
            var trail = Path()
            trail.move(to: p)
            var tail = p
            for step in 1...12 {
                guard let sample = point(at: head - direction * length * Double(step) / 12) else { break }
                trail.addLine(to: sample)
                tail = sample
            }
            guard p != tail else { continue }
            light.stroke(
                trail,
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.93), .white.opacity(0)]), startPoint: p, endPoint: tail),
                style: StrokeStyle(lineWidth: 3, lineCap: .round))
            light.fill(
                Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)),
                with: .radialGradient(
                    Gradient(colors: [.white, .white.opacity(0.4), .white.opacity(0)]), center: p, startRadius: 1,
                    endRadius: 8))
        }
    }
}

#if os(iOS)
struct RouteGlow: View {
    let launch: Date
    let lights: RouteLights
    let pixels: [CGPoint?]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { tick in
            Canvas { ctx, _ in
                GlowPainter(lights: lights, pixels: pixels).glow(&ctx, elapsed: tick.date.timeIntervalSince(launch))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

}

// Update the projected path only when the camera changes. TimelineView animates
// independently of the Metal surface and the static route layer.
final class RouteGlowOverlay {
    private final class Projection: ObservableObject {
        @Published var pixels: [CGPoint?] = []
    }
    private struct Content: View {
        @ObservedObject var path: Projection
        let lights: RouteLights
        let launch: Date
        var body: some View {
            if !path.pixels.isEmpty {
                RouteGlow(launch: launch, lights: lights, pixels: path.pixels)
            }
        }
    }
    private let path = Projection()
    private var view: UIView?

    func clear() {
        view?.removeFromSuperview()
        view = nil
        path.pixels = []
    }

    @MainActor func install(in parent: UIView, focus: FlightNavigation.Focus, flights: [Flight]) {
        clear()
        let content = Content(path: path, lights: focus.lights(for: flights), launch: focus.launch)
        let overlay = UIHostingConfiguration { content.ignoresSafeArea() }.margins(.all, 0).makeContentView()
        overlay.backgroundColor = .clear
        overlay.isUserInteractionEnabled = false
        overlay.frame = parent.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        parent.addSubview(overlay)
        view = overlay
    }

    func project(_ points: [CGPoint?]) {
        if view != nil { path.pixels = points }
    }
}

struct FlightGlobe: UIViewRepresentable {
    let viewport: MapViewport
    let book: FlightBook
    let catalog: Catalog
    let hidden: Set<String>
    let focus: FlightNavigation.Focus?
    let reduced: Bool
    let onSelect: ([Flight], String) -> Void
    let onFailure: () -> Void

    func makeUIView(context: Context) -> GlobeView {
        let globe = GlobeView()
        viewport.globe = globe
        globe.restore(viewport.camera)
        globe.prepare(onFailure: onFailure)
        return globe
    }

    func updateUIView(_ view: GlobeView, context: Context) {
        view.update(self, daylight: context.environment.colorScheme == .light)
    }
    static func dismantleUIView(_ view: GlobeView, coordinator: ()) { view.teardown() }
}

private struct InkStroke {
    let tint: CGColor
    let second: CGColor?
    let shadow: CGColor?
    let dash: [CGFloat]
    let phase: CGFloat
}

/// A conservative range for all projected samples of a route. Linear projection
/// also keeps the line between any two samples inside these bounds.
private struct RouteEnvelope {
    let center: SIMD3<Double>
    let extent: SIMD3<Double>

    init(_ points: [SIMD3<Double>]) {
        var low = points.first ?? .zero
        var high = low
        for point in points {
            low = simd_min(low, point)
            high = simd_max(high, point)
        }
        center = (low + high) * 0.5
        extent = (high - low) * 0.5
    }

    func range(along axis: SIMD3<Double>) -> (low: Double, high: Double) {
        let middle = simd_dot(center, axis)
        let spread = simd_dot(extent, SIMD3(abs(axis.x), abs(axis.y), abs(axis.z)))
        return (middle - spread, middle + spread)
    }
}

private struct SegmentInk {
    let strokes: [InkStroke]
    let points: [SIMD3<Double>]
    let envelope: RouteEnvelope
    let featured: Bool
    let flights: [Flight]
}

private struct ScreenRoute {
    let path: CGPath
    let samples: [CGPoint]
    let ink: SegmentInk
}

private struct ScreenAirport {
    let point: CGPoint
    let code: String
    let rect: CGRect?
    let flights: [Flight]
}

private final class InkView: UIView {
    weak var globe: GlobeView?
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        globe?.drawRoutes(context)
    }
}

final class GlobeView: UIView, UIGestureRecognizerDelegate {
    private var current: FlightGlobe?
    private let earth = EarthSurface(frame: .zero, device: MTLCreateSystemDefaultDevice())
    private let ink = InkView()
    private let glow = RouteGlowOverlay()
    private(set) var camera = GlobeCamera()
    private var restoring = false

    func restore(_ saved: GlobeCamera?) {
        guard let saved else { return }
        camera = saved
        restoring = true
    }

    private var routes: [SegmentInk] = []
    private var airports: [(code: String, position: SIMD3<Double>, flights: [Flight])] = []
    private var displayedRoutes: [ScreenRoute] = []
    private var displayedAirports: [ScreenAirport] = []
    private var needsFit = true
    private var fitted = false
    private var setup: Task<Void, Never>?
    private var ready = false
    private var fitSize = CGSize.zero
    private var manuallyPositioned = false
    private var start = GlobeCamera(), target = GlobeCamera()
    private var clock: CADisplayLink?
    private var gestureClock: CADisplayLink?
    private var panning = false
    private var pinching = false
    private var isTrackingGesture: Bool { panning || pinching }
    private var lastPaintWasInteractive = false
    private var began: CFTimeInterval = 0
    private var movingDuration: Double = 0
    private var radius: CGFloat { GlobeCamera.phoneRadius(bounds.size) * camera.zoom }
    func prepare(onFailure: @escaping () -> Void) {
        setup = Task { [weak self] in
            do {
                let resources = try await EarthResources.shared.value
                guard let self, !Task.isCancelled else { return }
                try self.earth.prepare(resources)
                self.insertSubview(self.earth, belowSubview: self.ink)
                self.ready = true
                self.setNeedsLayout()
            } catch {
                if !Task.isCancelled { onFailure() }
            }
        }
        ink.isOpaque = false
        ink.isUserInteractionEnabled = false
        ink.backgroundColor = .clear
        ink.globe = self
        addSubview(ink)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let double = UITapGestureRecognizer(target: self, action: #selector(zoomIn))
        double.numberOfTapsRequired = 2
        tap.require(toFail: double)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoom))
        pan.delegate = self
        pinch.delegate = self
        for gesture in [tap, double, pan, pinch] { addGestureRecognizer(gesture) }
    }

    func teardown() {
        glow.clear()
        setup?.cancel()
        stopGestureFrames()
        pause()
    }

    func update(_ input: FlightGlobe, daylight: Bool) {
        if current == nil || earth.daylight != daylight {
            backgroundColor = daylight ? UIColor(red: 0.92, green: 0.96, blue: 1, alpha: 1)
                                       : UIColor(red: 0.015, green: 0.033, blue: 0.076, alpha: 1)
            earth.daylight = daylight
            earth.setNeedsDisplay()
        }
        let old = current
        current = input
        guard old?.book != input.book || old?.hidden != input.hidden || old?.focus != input.focus ||
              old?.reduced != input.reduced else { return }
        let visible = input.book.flights.filter { !input.hidden.contains($0.airline) }
        let selected = visible.first { $0.id == input.focus?.flight.id }
        var visits: [String: [Flight]] = [:]
        for f in visible {
            visits[f.dep, default: []].append(f)
            visits[f.arr, default: []].append(f)
        }
        airports = visits.compactMap { code, list in
            guard let a = input.catalog.airports[code] else { return nil }
            return (code, GlobeCamera.vector(a.lat, a.lon), list)
        }
        airports.sort { a, b in
            let aSelected = selected?.dep == a.code || selected?.arr == a.code
            let bSelected = selected?.dep == b.code || selected?.arr == b.code
            if aSelected != bSelected { return aSelected }
            return a.flights.count == b.flights.count ? a.code < b.code : a.flights.count > b.flights.count
        }
        let wasEmpty = routes.isEmpty
        routes = FlightGroup.ranked(visible, by: \.route).compactMap { group -> SegmentInk? in
            guard let first = group.flights.first else { return nil }
            let highlighted = selected?.route == first.route
            let f = highlighted ? selected ?? first : first
            guard let a = input.catalog.airports[f.dep], let b = input.catalog.airports[f.arr] else { return nil }
            let arc = RouteGeometry.arc(from: a, to: b).map { GlobeCamera.vector($0.lat, $0.lon) }
            let bands = RouteGeometry.carrierBands(group.flights, globe: true)
            let strokes = bands.map { band -> InkStroke in
                let carrier = input.catalog.carrier(band.code)
                let tint = UIColor(carrier.tint).cgColor
                return InkStroke(tint: tint, second: carrier.color2 == nil ? nil : UIColor(carrier.second).cgColor,
                                 shadow: tint.copy(alpha: 0.64), dash: band.dash, phase: band.phase)
            }
            return SegmentInk(strokes: strokes, points: arc, envelope: RouteEnvelope(arc),
                              featured: highlighted, flights: group.flights)
        }
        .sorted { !$0.featured && $1.featured }
        glow.clear()
        if !input.reduced, let focus = input.focus, let route = routes.first(where: \.featured) {
            glow.install(in: self, focus: focus, flights: route.flights)
        }
        needsFit = !fitted || wasEmpty || (old?.focus != input.focus && input.focus != nil) ||
            old?.book.flights.isEmpty != input.book.flights.isEmpty ||
            (!manuallyPositioned && (old?.book.flights != input.book.flights || old?.hidden != input.hidden))
        if needsFit { setNeedsLayout() }
        else { animate(to: camera, duration: 0) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard ready, window != nil else { return }
        earth.frame = bounds
        ink.frame = bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        if restoring {
            restoring = false
            needsFit = false
            fitted = true
            fitSize = bounds.size
            paint(interactive: false)
        } else if needsFit || (!manuallyPositioned && fitSize != bounds.size) {
            needsFit = false
            fitSize = bounds.size
            manuallyPositioned = false
            let focused = routes.first(where: \.featured)
            let points = focused?.points ?? airports.map(\.position)
            let aspect = Double(bounds.width / bounds.height)
            let destination = GlobeCamera.fit(points, aspect: aspect, focused: focused != nil)
            if !fitted { camera = GlobeCamera(longitude: destination.longitude - 22, latitude: destination.latitude - 6) }
            animate(to: destination, duration: fitted ? 0.78 : 1.1)
            fitted = true
        } else { paint(interactive: isTrackingGesture) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopGestureFrames()
            pause()
        } else { setNeedsLayout() }
    }

    private func stopGestureFrames() {
        gestureClock?.invalidate()
        gestureClock = nil
        panning = false
        pinching = false
    }

    private func scheduleGestureFrame() {
        guard window != nil else { return }
        if gestureClock == nil {
            let display = CADisplayLink(target: self, selector: #selector(flushGestureFrame))
            display.preferredFramesPerSecond = 60
            display.add(to: .main, forMode: .common)
            gestureClock = display
        }
        gestureClock?.isPaused = false
    }

    @objc private func flushGestureFrame(_ display: CADisplayLink) {
        display.isPaused = true
        // Pan and pinch may both report in one screen refresh. Draw once with
        // the latest camera rather than projecting and repainting in both callbacks.
        paint(interactive: isTrackingGesture)
    }

    func pause() {
        clock?.invalidate()
        clock = nil
    }

    private func animate(to end: GlobeCamera, duration: Double) {
        pause()
        gestureClock?.isPaused = true
        if current?.reduced != false || window == nil || duration == 0 {
            camera = end
            paint(interactive: isTrackingGesture)
            return
        }
        start = camera
        target = end
        movingDuration = duration
        paint(interactive: true)
        began = CACurrentMediaTime()
        let display = CADisplayLink(target: self, selector: #selector(tick))
        display.preferredFramesPerSecond = 60
        display.add(to: .main, forMode: .common)
        clock = display
    }

    @objc private func tick(_ sender: CADisplayLink) {
        let elapsed = max(0, sender.timestamp - began)
        let t = movingDuration > 0 ? min(1, elapsed / movingDuration) : 1
        let motion = t * t * (3 - 2 * t)
        let old = camera
        camera = start.toward(target, at: motion)
        if t == 1 { pause() }
        if t < 1 || lastPaintWasInteractive || old.longitude != camera.longitude || old.latitude != camera.latitude || old.zoom != camera.zoom {
            paint(interactive: t < 1)
        } else { ink.setNeedsDisplay() }
    }

    private func paint(interactive: Bool) {
        guard ready, window != nil, radius > 0 else { return }
        lastPaintWasInteractive = interactive
        earth.update(camera: camera, radius: radius, interactive: interactive)
        let x = camera.right, y = camera.up, z = camera.front
        let r = radius
        func project(_ v: SIMD3<Double>) -> CGPoint {
            CGPoint(x: bounds.midX + r * simd_dot(v,x), y: bounds.midY - r * simd_dot(v,y))
        }
        let margin: CGFloat = 16 // Include both stroke and its glow near screen edges.
        let halfWidth = Double((bounds.width * 0.5 + margin) / r)
        let halfHeight = Double((bounds.height * 0.5 + margin) / r)
        if current?.reduced == false, current?.focus != nil, let route = routes.first(where: \.featured) {
            glow.project(route.points.map { simd_dot(z, $0) > 0 ? project($0) : nil })
        }
        displayedRoutes = routes.compactMap { route in
            let horizontal = route.envelope.range(along: x)
            let vertical = route.envelope.range(along: y)
            guard horizontal.low <= halfWidth, horizontal.high >= -halfWidth,
                  vertical.low <= halfHeight, vertical.high >= -halfHeight,
                  route.envelope.range(along: z).high > 0 else { return nil }
            let path = CGMutablePath()
            var samples = [CGPoint]()
            samples.reserveCapacity(route.points.count)
            var drawing = false
            for point in route.points {
                guard simd_dot(z, point) > 0 else { drawing = false; continue }
                let screen = project(point)
                if drawing { path.addLine(to: screen) } else { path.move(to: screen) }
                samples.append(screen)
                drawing = true
            }
            guard samples.count > 1, path.boundingBox.insetBy(dx: -margin, dy: -margin).intersects(bounds) else { return nil }
            return ScreenRoute(path: path, samples: samples, ink: route)
        }
        let safe = bounds.inset(by: UIEdgeInsets(top: bounds.height > 600 ? 112 : 64, left: 6,
                                                bottom: bounds.height > 600 ? 164 : 110, right: 6))
        var labels: [CGRect] = []
        displayedAirports = airports.compactMap { point in
            guard simd_dot(point.position, z) > 0 else { return nil }
            let p = project(point.position)
            guard bounds.contains(p) else { return nil }
            var label: CGRect?
            for delta in [CGPoint(x: -19, y: -30), CGPoint(x: -19, y: 10), CGPoint(x: 10, y: -10), CGPoint(x: -48, y: -10)] {
                let area = CGRect(x: p.x + delta.x, y: p.y + delta.y, width: 38, height: 20)
                if safe.contains(area) && !labels.contains(where: { $0.intersects(area) }) {
                    label = area
                    labels.append(area.insetBy(dx: -3, dy: -2))
                    break
                }
            }
            return ScreenAirport(point: p, code: point.code, rect: label, flights: point.flights)
        }
        ink.setNeedsDisplay()
        if !interactive, UIAccessibility.isVoiceOverRunning { updateAccessibility() }
    }

    private func updateAccessibility() {
        accessibilityElements = displayedAirports.map { pin in
            let item = UIAccessibilityElement(accessibilityContainer: self)
            item.accessibilityLabel = L("{0}，{1} 段航班", "\(pin.code)", "\(pin.flights.count)")
            item.accessibilityTraits = .button
            item.accessibilityFrameInContainerSpace = CGRect(x: pin.point.x - 22, y: pin.point.y - 22, width: 44, height: 44)
            item.accessibilityCustomActions = [UIAccessibilityCustomAction(name: L("查看航班")) { [weak self] _ in
                self?.current?.onSelect(pin.flights, pin.code)
                return true
            }]
            return item
        }
    }

    fileprivate func drawRoutes(_ context: CGContext) {
        guard current != nil else { return }
        context.setLineCap(.round)
        for line in displayedRoutes {
            let width: CGFloat = line.ink.featured ? 3.2 : 2.05
            context.saveGState()
            let strokes = line.ink.strokes
            let paired = strokes.contains { $0.second != nil }
            context.setLineDash(phase: 0, lengths: [])
            if strokes.count > 1 {
                context.setStrokeColor(UIColor.label.resolvedColor(with: traitCollection).withAlphaComponent(0.45).cgColor)
                context.setLineWidth((paired ? width + 2 : width) + 1.6)
                context.addPath(line.path)
                context.strokePath()
            }
            for stroke in strokes {
                if !stroke.dash.isEmpty { context.setLineDash(phase: stroke.phase, lengths: stroke.dash) }
                // Shadows need temporary backing stores and blurry edges add little
                // during motion, particularly when a close-up route spans the viewport.
                if !lastPaintWasInteractive {
                    context.setShadow(offset: .zero, blur: 7, color: stroke.shadow)
                }
                context.setStrokeColor(stroke.tint)
                context.setLineWidth(paired ? width + 2 : width)
                context.addPath(line.path)
                context.strokePath()
                if let second = stroke.second {
                    context.setLineWidth(width * 0.8)
                    context.setStrokeColor(second)
                    context.addPath(line.path)
                    context.strokePath()
                }
            }
            context.restoreGState()
        }
        for pin in displayedAirports {
            let p = pin.point
            let circle = CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)
            context.setFillColor(UIColor.black.withAlphaComponent(0.38).cgColor)
            context.fillEllipse(in: circle.insetBy(dx: -2, dy: -2))
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: circle)
            context.setFillColor(UIColor(red: 0.06, green: 0.44, blue: 0.62, alpha: 1).cgColor)
            context.fillEllipse(in: circle.insetBy(dx: 2, dy: 2))
        }
        let font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        for pin in displayedAirports {
            guard let rect = pin.rect else { continue }
            UIColor(red: 0.025, green: 0.082, blue: 0.14, alpha: 0.86).setFill()
            let label = UIBezierPath(roundedRect: rect, cornerRadius: 6)
            label.fill()
            UIColor.white.withAlphaComponent(0.22).setStroke()
            label.lineWidth = 0.6
            label.stroke()
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
            let size = (pin.code as NSString).size(withAttributes: attributes)
            (pin.code as NSString).draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        // A tap can arrive before the coalesced frame after the final touch.
        if lastPaintWasInteractive && !isTrackingGesture {
            gestureClock?.isPaused = true
            paint(interactive: false)
        }
        let p = gesture.location(in: self)
        if let pin = displayedAirports.first(where: { $0.rect?.contains(p) == true || hypot(p.x - $0.point.x, p.y - $0.point.y) < 12 }) {
            current?.onSelect(pin.flights, pin.code)
            return
        }
        var hit: ScreenRoute?, distance: CGFloat = 14
        for line in displayedRoutes {
            for (a,b) in zip(line.samples, line.samples.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y
                let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / max(0.001, dx * dx + dy * dy)))
                let d = hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
                if d < distance { distance = d; hit = line }
            }
        }
        if let hit { current?.onSelect(hit.ink.flights, hit.ink.flights.first?.route ?? L("航线")) }
        else if current?.focus != nil { current?.onSelect([], "") }
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        let state = gesture.state
        guard state != .possible else { return }
        panning = state == .began || state == .changed
        manuallyPositioned = true
        if state == .began { pause() }
        let gain = 180 / (.pi * max(1, radius))
        if panning || state == .ended {
            let d = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            camera.longitude -= d.x * gain / max(0.16, cos(camera.latitude * .pi / 180))
            camera.latitude = min(89.9, max(-89.9, camera.latitude + d.y * gain))
        }
        if state == .ended && !pinching && current?.reduced == false {
            let v = gesture.velocity(in: self)
            var end = camera
            end.longitude -= min(50, max(-50, v.x * gain * 0.13))
            end.latitude = min(89.9, max(-89.9, end.latitude + v.y * gain * 0.11))
            animate(to: end, duration: 0.44)
        } else { scheduleGestureFrame() }
    }

    @objc private func zoom(_ gesture: UIPinchGestureRecognizer) {
        let state = gesture.state
        guard state != .possible else { return }
        pinching = state == .began || state == .changed
        manuallyPositioned = true
        if state == .began { pause() }
        if pinching || state == .ended {
            camera.zoom = max(0.72, min(110, camera.zoom * gesture.scale))
            gesture.scale = 1
        }
        scheduleGestureFrame()
    }

    @objc private func zoomIn(_ gesture: UITapGestureRecognizer) {
        manuallyPositioned = true
        let point = gesture.location(in: self)
        let x = (point.x - bounds.midX) / radius, y = (bounds.midY - point.y) / radius
        var next = camera
        if x*x + y*y <= 1 {
            let world = camera.right * x + camera.up * y + camera.front * sqrt(1 - x*x - y*y)
            next.longitude = atan2(world.y, world.x) * 180 / .pi
            next.latitude = asin(max(-1, min(1, world.z))) * 180 / .pi
            next.zoom = min(110, camera.zoom * 2.1)
        }
        animate(to: next, duration: 0.48)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPinchGestureRecognizer || other is UIPinchGestureRecognizer
    }
}

#endif
