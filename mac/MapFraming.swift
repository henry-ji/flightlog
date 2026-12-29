import MapKit

struct MapFraming {
    let size: CGSize
    let sidebar: CGFloat

    var radius: Double { max(1, min(size.width - sidebar, size.height)) * 0.43 }

    // Match the globe's local scale at the center of the unobscured map.
    private func scale(_ latitude: Double) -> Double {
        GlobeCamera.mapUnitsPerPoint(latitude: latitude, radius: radius, world: MKMapSize.world.width)
    }

    func rect(for camera: GlobeCamera) -> MKMapRect {
        let latitude = min(85.05112878, max(-85.05112878, camera.latitude))
        let center = MKMapPoint(CLLocationCoordinate2D(
            latitude: latitude, longitude: camera.longitude.remainder(dividingBy: 360)))
        let units = scale(latitude) / camera.zoom
        return MKMapRect(
            x: center.x - (size.width + sidebar) * units / 2,
            y: center.y - size.height * units / 2,
            width: size.width * units, height: size.height * units)
    }

    func globe(for rect: MKMapRect) -> GlobeCamera {
        let units = rect.width / size.width
        let world = MKMapSize.world.width
        let x = rect.midX + sidebar * units / 2
        let center = MKMapPoint(x: x - floor(x / world) * world, y: rect.midY).coordinate
        return GlobeCamera(longitude: center.longitude, latitude: center.latitude,
                           zoom: min(40, max(0.6, scale(center.latitude) / units)))
    }
}

struct LinearZoom {
    let start: Double
    let end: Double

    func scale(at progress: Double) -> Double {
        if progress >= 1 { return end }
        return start + (end - start) * max(0, progress)
    }
}

extension MapFraming {
    // Interpolate magnification, not the inverse (the visible map width).
    func zoomed(_ rect: MKMapRect, by factor: Double) -> MKMapRect {
        let anchor = (size.width + sidebar) / (2 * size.width)
        let width = rect.width / factor, height = rect.height / factor
        return MKMapRect(x: rect.minX + (rect.width - width) * anchor,
                         y: rect.midY - height / 2, width: width, height: height)
    }
}
