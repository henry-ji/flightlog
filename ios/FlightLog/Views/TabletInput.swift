import MetalKit
import SwiftUI

struct TabletGlass: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if opaque || contrast == .increased {
            content.background(Color.deck, in: RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(.secondary))
        } else {
            content.glass(radius)
        }
    }
}

struct TabletMapTools: View {
    @Binding var style: Int
    @Binding var settings: Bool

    var body: some View {
        HStack(spacing: 10) {
            Picker(L("底图"), selection: $style) {
                Text(T("地球", "Globe")).tag(0)
                Text(T("街道", "Street")).tag(1)
                Text(T("卫星", "Satellite")).tag(2)
                Text(T("暗色", "Dark")).tag(3)
            }.pickerStyle(.segmented).frame(maxWidth: 280).padding(6).panel(24)
            Button { settings = true } label: {
                Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44).panel(22)
            }.accessibilityLabel(L("设置")).keyboardShortcut(",", modifiers: .command)
        }.foregroundStyle(.primary)
    }
}

struct TabletFlightActions: View {
    let flight: Flight
    let inspect, replay, edit, close: () -> Void

    private var info: some View {
        Button(action: inspect) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(flight.num)   \(flight.dep) → \(flight.arr)").font(.headline)
                Text([flight.date, flight.reg, flight.aircraft].filter { !$0.isEmpty }.joined(separator: "  "))
                    .font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.75).frame(minHeight: 44)
        }.accessibilityHint(L("航班详情"))
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button(action: replay) { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }
                .accessibilityLabel(T("重播整条航线", "Replay all flights on this route"))
            Button(action: edit) { Image(systemName: "pencil").frame(width: 44, height: 44) }
                .accessibilityLabel(L("编辑"))
            Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel(L("关闭"))
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { info.fixedSize(); actions }
            VStack(spacing: 0) { info; actions }
        }.buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 8).panel(24)
    }
}

// The Mac atlas and the summary both supply their own Metal camera and canvas.
// Match the drawable to its final UIKit bounds, including live window resizing.
struct Planet: UIViewRepresentable {
    var zoom: ButtonZoom?
    let camera: GlobeCamera
    let radius: CGFloat
    let moving: Bool
    let light: Bool
    let failed: () -> Void

    final class Surface: UIView {
        let earth = EarthSurface(frame: .zero, device: MTLCreateSystemDefaultDevice())
        var model: Planet?
        var ready = false
        override func layoutSubviews() {
            super.layoutSubviews()
            earth.frame = bounds
            render()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            render()
        }
        func render() {
            guard let model, ready, window != nil, !earth.bounds.isEmpty else { return }
            earth.daylight = model.light
            earth.update(camera: model.camera, radius: model.radius, interactive: model.moving)
            earth.draw()
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.addSubview(view.earth)
        zoom?.surface = view
        Task { @MainActor [weak view] in
            do {
                let resources = try await EarthResources.shared.value
                guard let view else { return }
                try view.earth.prepare(resources)
                view.ready = true
                view.render()
            } catch { view?.model?.failed() }
        }
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.model = self
        view.render()
    }
}

// Recognizers live on the map alone. A scroll or handle drag inside the
// floating panel never enters this gesture chain.
struct GlobeInput: UIViewRepresentable {
    @Binding var camera: GlobeCamera
    @Binding var moving: Bool
    let radius: CGFloat
    let zoom: ButtonZoom
    let tap: (CGPoint) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    final class Surface: UIView {
        var input: GlobeInput?

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard let input else { return }
            switch gesture.state {
            case .began:
                input.zoom.stop()
                input.moving = true
            case .changed:
                let delta = gesture.translation(in: self)
                gesture.setTranslation(.zero, in: self)
                let scale = 60 / max(1, input.radius)
                input.camera.longitude -= delta.x * scale
                input.camera.latitude = min(89, max(-89, input.camera.latitude + delta.y * scale))
            default:
                input.moving = false
                guard gesture.state == .ended, !input.reduced else { return }
                let velocity = gesture.velocity(in: self)
                guard hypot(velocity.x, velocity.y) > 160 else { return }
                let start = input.camera
                let scale = 60 / max(1, input.radius) * 0.12
                input.zoom.animate(duration: 0.36) { t in
                    let distance = scale * (1 - pow(1 - t, 3))
                    var next = start
                    next.longitude -= velocity.x * distance
                    next.latitude = min(89, max(-89, start.latitude + velocity.y * distance))
                    input.camera = next
                }
            }
        }
        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard let input else { return }
            if gesture.state == .began { input.zoom.stop() }
            input.moving = gesture.state == .began || gesture.state == .changed
            input.camera.zoom = min(40, max(0.6, input.camera.zoom * gesture.scale))
            gesture.scale = 1
        }
        @objc func selectPoint(_ gesture: UITapGestureRecognizer) {
            input?.zoom.stop()
            input?.tap(gesture.location(in: self))
        }
        @objc func enlarge(_ gesture: UITapGestureRecognizer) {
            guard let input else { return }
            input.zoom.run(from: input.camera.zoom, factor: 2, limits: 0.6...40,
                           reduced: input.reduced) { input.camera.zoom = $0 }
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        let pan = UIPanGestureRecognizer(target: view, action: #selector(Surface.pan))
        pan.maximumNumberOfTouches = 1
        pan.allowedScrollTypesMask = .all
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: view, action: #selector(Surface.pinch)))
        let tap = UITapGestureRecognizer(target: view, action: #selector(Surface.selectPoint))
        let double = UITapGestureRecognizer(target: view, action: #selector(Surface.enlarge))
        double.numberOfTapsRequired = 2
        tap.require(toFail: double)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(double)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) { view.input = self }
}
