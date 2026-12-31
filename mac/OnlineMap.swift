import MapKit
import SwiftUI

#if os(macOS)
private final class EsriTiles: MKTileOverlay {
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 10
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private static let images: NSCache<NSURL, NSData> = {
        let cache = NSCache<NSURL, NSData>()
        cache.totalCostLimit = 32 << 20
        return cache
    }()
    var onFailure: (@MainActor @Sendable (MKMapRect) -> Void)?

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let url = url(forTilePath: path)
        if let image = Self.images.object(forKey: url as NSURL) {
            result(image as Data, nil)
            return
        }
        let failure = onFailure
        let side = MKMapSize.world.width / pow(2, Double(path.z))
        let area = MKMapRect(x: Double(path.x) * side, y: Double(path.y) * side, width: side, height: side)
        Self.queue.addOperation {
            let alternate =
                URL(
                    string: url.absoluteString.replacingOccurrences(
                        of: "server.arcgisonline.com", with: "services.arcgisonline.com")) ?? url
            for endpoint in [url, alternate, url, alternate] {
                guard let data = FlightLogTile(endpoint),
                    let source = CGImageSourceCreateWithData(data as CFData, nil),
                    CGImageSourceGetCount(source) > 0
                else { continue }
                Self.images.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
                result(data, nil)
                return
            }
            result(nil, URLError(.cannotLoadFromNetwork))
            Task { @MainActor in failure?(area) }
        }
    }
}

typealias OnlineRepresentable = NSViewRepresentable
typealias OnlineTap = NSClickGestureRecognizer
#else
typealias OnlineRepresentable = UIViewRepresentable
typealias OnlineTap = UITapGestureRecognizer

private final class EsriTiles: MKTileOverlay {
    var onFailure: (@MainActor @Sendable (MKMapRect) -> Void)?

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let failure = onFailure
        super.loadTile(at: path) { data, error in
            result(data, error)
            if error != nil {
                let side = MKMapSize.world.width / pow(2, Double(path.z))
                let area = MKMapRect(x: Double(path.x) * side, y: Double(path.y) * side, width: side, height: side)
                Task { @MainActor in failure?(area) }
            }
        }
    }
}
#endif

struct MapTarget {
    let id = UUID()
    let rect: MKMapRect
    var exact = false
}

struct OnlineMap: OnlineRepresentable {
    let zoom: ButtonZoom
    let style: Int
    let sidebarWidth: CGFloat
    let target: MapTarget?
    @Binding var viewport: MKMapRect
    @Binding var failed: Bool
    let reload: Int
    let tap: (CGPoint) -> Void

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: OnlineMap
        var targetID: UUID?
        var layer: MKTileOverlay?
        var style = 0
        var reload = 0
        init(_ parent: OnlineMap) { self.parent = parent }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            return MKOverlayRenderer(overlay: overlay)
        }

        #if os(iOS)
        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard parent.zoom.running else { return }
            for view in [mapView] + mapView.subviews {
                for gesture in view.gestureRecognizers ?? [] {
                    if gesture.state == .began || gesture.state == .changed {
                        parent.zoom.stop()
                        return
                    }
                }
            }
        }
        #endif

        private var pendingViewport = false

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            // ButtonZoom publishes the viewport in the display callback itself.
            guard !parent.zoom.running, !pendingViewport else { return }
            pendingViewport = true
            DispatchQueue.main.async { [weak self, weak mapView] in
                guard let self else { return }
                self.pendingViewport = false
                guard let mapView, self.parent.zoom.surface === mapView, !self.parent.zoom.running else { return }
                let rect = mapView.visibleMapRect
                if rect.width > 0, !rect.isNull, !MKMapRectEqualToRect(self.parent.viewport, rect) {
                    self.parent.viewport = rect
                }
            }
        }

        @objc func clicked(_ gesture: OnlineTap) {
            guard let view = gesture.view else { return }
            var point = gesture.location(in: view)
            #if os(macOS)
            if !view.isFlipped { point.y = view.bounds.height - point.y }
            #endif
            parent.tap(point)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    #if os(macOS)
    func makeNSView(context: Context) -> MKMapView { makeMap(context) }
    func updateNSView(_ map: MKMapView, context: Context) { updateMap(map, context) }
    #else
    func makeUIView(context: Context) -> MKMapView { makeMap(context) }
    func updateUIView(_ map: MKMapView, context: Context) { updateMap(map, context) }
    #endif

    private func makeMap(_ context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        zoom.surface = map
        #if os(macOS)
        map.showsZoomControls = false
        #else
        map.isMultipleTouchEnabled = true
        map.showsTraffic = false
        #endif
        map.showsCompass = false
        let tap = OnlineTap(target: context.coordinator, action: #selector(Coordinator.clicked(_:)))
        #if os(iOS)
        tap.cancelsTouchesInView = false
        for case let other as UITapGestureRecognizer in map.gestureRecognizers ?? [] where other.numberOfTapsRequired > 1 {
            tap.require(toFail: other)
        }
        #endif
        map.addGestureRecognizer(tap)
        return map
    }

    private func updateMap(_ map: MKMapView, _ context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        #if os(iOS)
        map.overrideUserInterfaceStyle = style == 3 ? .dark : .unspecified
        if style == 3 {
            if let old = coordinator.layer { map.removeOverlay(old) }
            coordinator.layer = nil
            coordinator.style = style
        }
        #endif
        if style != 3 && (coordinator.style != style || coordinator.reload != reload) {
            coordinator.reload = reload
            if let old = coordinator.layer { map.removeOverlay(old) }
            let service = style == 2 ? "World_Imagery" : "World_Street_Map"
            let tiles = EsriTiles(
                urlTemplate:
                    "https://server.arcgisonline.com/ArcGIS/rest/services/\(service)/MapServer/tile/{z}/{y}/{x}")
            tiles.onFailure = { [weak coordinator, weak tiles, weak map] area in
                guard let coordinator, let tiles, let map, coordinator.layer === tiles,
                    map.visibleMapRect.intersects(area),
                    area.width / map.visibleMapRect.width * map.bounds.width < 780
                else { return }
                coordinator.parent.failed = true
            }
            tiles.canReplaceMapContent = true
            tiles.tileSize = CGSize(width: 512, height: 512)
            tiles.maximumZ = 19
            coordinator.layer = tiles
            coordinator.style = style
            map.addOverlay(tiles, level: .aboveLabels)
        }
        if let target, coordinator.targetID != target.id {
            coordinator.targetID = target.id
            DispatchQueue.main.async { [weak map] in
                guard let map, coordinator.targetID == target.id else { return }
                map.setVisibleMapRect(
                    target.rect,
                    edgePadding: target.exact ? AtlasInsets() : AtlasInsets(top: 85, left: sidebarWidth + 48, bottom: 110, right: 65),
                    animated: false)
                coordinator.mapViewDidChangeVisibleRegion(map)
            }
        }
    }
}
