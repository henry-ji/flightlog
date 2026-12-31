import MapKit
import MetalKit
import SwiftUI
import simd

#if os(macOS)
typealias AtlasSurface = NSView
typealias AtlasInsets = NSEdgeInsets
#else
typealias AtlasSurface = UIView
typealias AtlasInsets = UIEdgeInsets
#endif

@MainActor final class ButtonZoom: ObservableObject {
    weak var surface: AtlasSurface? {
        didSet {
            guard surface !== oldValue else { return }
            link?.invalidate()
            link = nil
            updateLink()
        }
    }
    // Only the light overlay observes this clock. A stationary globe stays idle.
    @Published private(set) var timestamp = CACurrentMediaTime()
    var glowActive = false { didSet { updateLink() } }
    private var duration = 0.25
    private var link: CADisplayLink?
    var running: Bool { frame != nil }
    private var began = 0.0
    private var frame: ((Double) -> Void)?
    private var destination: Double?
    private var monitor: Any?

    private func updateLink() {
        guard let surface, running || glowActive else {
            link?.invalidate()
            link = nil
            return
        }
        guard link == nil else { return }
        #if os(macOS)
        let display = surface.displayLink(target: self, selector: #selector(tick))
        #else
        let display = CADisplayLink(target: self, selector: #selector(tick))
        #endif
        link = display
        display.add(to: .main, forMode: .common)
    }

    func stop() {
        frame = nil
        updateLink()
        destination = nil
        #if os(macOS)
        if let monitor { NSEvent.removeMonitor(monitor) }
        #endif
        monitor = nil
    }

    func run(from start: Double, factor: Double, limits: ClosedRange<Double>,
             reduced: Bool, apply: @escaping (Double) -> Void) {
        let pending = destination ?? start
        // Reverse immediately on an opposite click, accumulate repeated clicks.
        let base = (pending - start) * (factor - 1) > 0 ? pending : start
        let end = min(limits.upperBound, max(limits.lowerBound, base * factor))
        stop()
        guard surface != nil, !reduced, start != end else { apply(end); return }
        destination = end
        let zoom = LinearZoom(start: start, end: end)
        animate(duration: 0.25) { apply(zoom.scale(at: $0)) }
    }

    func animate(duration: Double, apply: @escaping (Double) -> Void) {
        guard surface != nil else { apply(1); return }
        frame = apply
        self.duration = duration
        began = CACurrentMediaTime()
        updateLink()
        #if os(macOS)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .leftMouseDragged]) {
            [weak self] event in
            if event.window === self?.surface?.window { self?.stop() }
            return event
        }
        #endif
    }

    @objc private func tick(_ sender: CADisplayLink) {
        guard sender === link, sender.targetTimestamp > timestamp else { return }
        timestamp = sender.targetTimestamp
        guard running else { return }
        let progress = min(1, max(0, (timestamp - began) / duration))
        frame?(progress)
        if progress >= 1 { stop() }
    }
}

private struct MacGlow: View {
    @ObservedObject var clock: ButtonZoom
    let launch: CFTimeInterval
    let painter: GlowPainter

    var body: some View {
        let elapsed = clock.timestamp - launch
        Canvas { ctx, _ in painter.glow(&ctx, elapsed: elapsed) }
            .accessibilityHidden(true)
    }
}

#if os(macOS)
struct Planet: NSViewRepresentable {
    var zoom: ButtonZoom? = nil
    let camera: GlobeCamera
    let radius: CGFloat
    let moving: Bool
    let light: Bool
    var failed: () -> Void

    func makeNSView(context: Context) -> EarthSurface {
        let view = EarthSurface(frame: .zero, device: MTLCreateSystemDefaultDevice())
        zoom?.surface = view
        Task { @MainActor in
            do {
                try view.prepare(try await EarthResources.shared.value)
                view.refreshSurface()
            } catch { failed() }
        }
        return view
    }
    func updateNSView(_ view: EarthSurface, context: Context) {
        view.daylight = light
        view.update(camera: camera, radius: radius, interactive: moving)
        // Submit this drawable in the same transaction as the route canvas.
        // A deferred AppKit display pass can otherwise lag a camera update.
        if zoom != nil, view.window != nil, !view.bounds.isEmpty, view.isPaused {
            view.needsDisplay = false
            view.draw()
        }
    }
}

// Keep AppKit pointer events above the Metal drawable. Only a release within
// the drag threshold counts as a selection, even if a drag returns to its origin.
private struct GlobeInput: NSViewRepresentable {
    @Binding var camera: GlobeCamera
    @Binding var moving: Bool
    var radius: CGFloat
    var tap: (CGPoint) -> Void

    class Surface: NSView {
        var input: GlobeInput?
        var origin = CGPoint.zero
        var initial = GlobeCamera()
        var dragged = false
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            origin = convert(event.locationInWindow, from: nil)
            initial = input?.camera ?? GlobeCamera()
            dragged = false
        }
        override func mouseDragged(with event: NSEvent) {
            guard let input else { return }
            let p = convert(event.locationInWindow, from: nil)
            let dx = p.x - origin.x
            let dy = p.y - origin.y
            guard dragged || hypot(dx, dy) > 4 else { return }
            dragged = true
            input.moving = true
            var next = initial
            let r = max(1, input.radius)
            next.longitude -= dx * 60 / r
            next.latitude = min(89, max(-89, next.latitude + dy * 60 / r))
            input.camera = next
        }
        override func mouseUp(with event: NSEvent) {
            input?.moving = false
            let p = convert(event.locationInWindow, from: nil)
            if !dragged && hypot(p.x - origin.x, p.y - origin.y) <= 4 { input?.tap(p) }
        }
        func zoom(_ factor: Double) {
            guard let input else { return }
            input.camera.zoom = min(40, max(0.6, input.camera.zoom * factor))
        }
        override func magnify(with event: NSEvent) {
            input?.moving = event.phase == .changed
            zoom(1 + event.magnification)
        }
        override func scrollWheel(with event: NSEvent) {
            if event.hasPreciseScrollingDeltas, let input {
                let r = max(1, input.radius)
                input.camera.longitude -= event.scrollingDeltaX * 60 / r
                input.camera.latitude = min(89, max(-89, input.camera.latitude + event.scrollingDeltaY * 60 / r))
                input.moving = event.phase == .changed || event.momentumPhase == .changed
            } else {
                zoom(exp(event.scrollingDeltaY * 0.09))
            }
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
}

#endif

struct Atlas: View {
    let tracks: [Track]
    let selected: Flight?
    let launch: CFTimeInterval?
    let lights: RouteLights?
    let select: (Flight?, String?) -> Void
    @Binding var style: Int
    let sidebarWidth: CGFloat
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var camera = GlobeCamera()
    @State private var moving = false
    @State private var target: MapTarget?
    @State private var failed = false
    @State private var reload = 0
    @State private var viewport = MKMapRect.world
    @State private var metalFailed = false

    @State private var zoom = ButtonZoom()

    private func zoomBy(_ factor: Double) {
        if style == 0 {
            zoom.run(from: camera.zoom, factor: factor, limits: 0.6...40, reduced: reduced) {
                camera.zoom = $0
            }
        } else if let map = zoom.surface as? MKMapView, map.bounds.width > 0 {
            let rect = map.visibleMapRect
            guard !rect.isNull, rect.width > 0 else { return }
            let framing = MapFraming(size: map.bounds.size, sidebar: sidebarWidth)
            let start = MKMapSize.world.width / rect.width
            zoom.run(from: start, factor: factor, limits: 0.01...1_048_576, reduced: reduced) { [weak map] scale in
                guard let map else { return }
                let next = framing.zoomed(rect, by: scale / start)
                map.setVisibleMapRect(next, edgePadding: AtlasInsets(), animated: false)
                viewport = map.visibleMapRect
            }
        }
    }

    private func fit(_ f: Flight? = nil, animated: Bool = false) {
        failed = false
        zoom.stop()
        let places = tracks.filter { f == nil || $0.flight.route == f?.route }.flatMap {
            [$0.points.first!, $0.points.last!]
        }
        let end = GlobeCamera.fit(places.map(\.vector), aspect: 1, focused: f != nil)
        if animated && !reduced && style == 0 {
            let origin = camera
            zoom.animate(duration: 0.42) { t in
                camera = origin.toward(end, at: t * t * (3 - 2 * t))
            }
        } else {
            camera = end
        }
        guard style != 0 else { return }
        guard let lon = RouteGeometry.interval(places.map(\.lon), period: 360) else {
            target = MapTarget(rect: .world)
            return
        }
        let world = MKMapSize.world.width
        let ys = places.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)).y }
        let top = ys.min()!
        let bottom = ys.max()!
        let width = max(world / 180, (lon.upperBound - lon.lowerBound) * world / 360)
        let height = max(world / 180, bottom - top)
        let x = ((lon.upperBound + lon.lowerBound) / 2 + 180) * world / 360
        target = MapTarget(
            rect: MKMapRect(x: x - width / 2, y: (top + bottom - height) / 2, width: width, height: height))
    }

    func artwork(_ model: Projected) -> some View {
        ZStack {
            Canvas { ctx, _ in model.draw(&ctx, selected: selected) }
            if let launch, let lights, !reduced,
                let line = model.lines.first(where: { $0.track.flight.route == selected?.route })
            {
                MacGlow(clock: zoom, launch: launch, painter: GlowPainter(lights: lights, pixels: line.pixels))
            }
        }.allowsHitTesting(false)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let framing = MapFraming(size: size, sidebar: sidebarWidth)
            Color.clear.onChange(of: style) { old, new in
                zoom.stop()
                failed = false
                guard size.width > 0, size.height > 0 else { return }
                if old == 0 {
                    moving = false
                    viewport = framing.rect(for: camera)
                    target = MapTarget(rect: viewport, exact: true)
                } else if new == 0 {
                    target = nil
                    camera = framing.globe(for: viewport)
                }
            }
            if style == 0 {
                let camera = self.camera
                let r = framing.radius * camera.zoom
                let model = Projected(tracks, selected: selected, framing: framing, camera: camera)
                Planet(zoom: zoom, camera: camera, radius: r, moving: moving || zoom.running, light: scheme == .light) {
                    metalFailed = true
                    style = 1
                }
                .frame(width: size.width + sidebarWidth, height: size.height)
                .frame(width: size.width, height: size.height, alignment: .leading)
                .overlay { artwork(model) }
                .transaction { $0.animation = nil }
                .overlay {
                    #if os(iOS)
                    GlobeInput(camera: self.$camera, moving: $moving, radius: r, zoom: zoom) { model.hit($0, select: select) }
                    #else
                    GlobeInput(camera: self.$camera, moving: $moving, radius: r) { model.hit($0, select: select) }
                    #endif
                }
            } else {
                let model = Projected(tracks, selected: selected, size: size, viewport: viewport)
                OnlineMap(
                    zoom: zoom, style: style, sidebarWidth: sidebarWidth, target: target, viewport: $viewport, failed: $failed,
                    reload: reload
                ) {
                    model.hit($0, select: select)
                }
                .overlay { artwork(model) }
                .overlay(alignment: .top) {
                    if failed {
                        Button(T("部分地图未加载，点击重试", "Some tiles failed to load. Retry")) {
                            failed = false
                            reload += 1
                        }.buttonStyle(.plain).padding(10).panel().padding(.top, 65)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if style != 3 { Text(style == 2 ? "Esri · World Imagery" : "Esri · World Street Map")
                        .font(.caption2).padding(6).panel(9).padding(.leading, sidebarWidth).padding(.bottom, 10) }
                }
            }
        }
        .clipped()
        .ignoresSafeArea(edges: [.top, .bottom])
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                mapButton("plus", T("放大", "Zoom in")) { zoomBy(1.3) }
                Divider().frame(width: 20)
                mapButton("minus", T("缩小", "Zoom out")) { zoomBy(1 / 1.3) }
                mapButton("scope", T("显示全部航线", "Fit all routes")) { fit() }
            }.buttonStyle(.plain).font(.title3).padding(2).panel(21).padding(22)
        }
        .onAppear { fit(selected) }
        .onChange(of: launch != nil && lights != nil && !reduced, initial: true) { _, active in
            zoom.glowActive = active
        }
        .onDisappear { zoom.glowActive = false; zoom.stop() }
        .onChange(of: moving) { if moving { zoom.stop() } }
        .onChange(of: launch) { if launch != nil, let selected { fit(selected, animated: true) } }
        .onChange(of: tracks.map { $0.flight.route }) { fit(selected) }
        .alert(T("离线地球不可用，已切换至地图", "Globe unavailable. Switched to Maps."), isPresented: $metalFailed) {
            Button("OK") {}
        }
    }

    private func mapButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                #if os(iOS)
                .frame(width: 44, height: 44)
                #else
                .frame(width: 40, height: 36)
                #endif
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .help(title)
    }
}
