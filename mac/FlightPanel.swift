import SwiftUI

// The list keeps its full layout and scroll position as the glass bounds shrink.
struct FlightPanel<Header: View, Content: View>: View {
    @Binding var collapsed: Bool
    let height: CGFloat
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var translation: CGFloat = 0
    @State private var hovering = false

    private var spring: Animation? { reduced ? nil : .spring(response: 0.39, dampingFraction: 0.86) }

    var body: some View {
        let compact: CGFloat = 68
        let travel = max(1, height - compact)
        let offset = (collapsed ? travel : 0) + translation
        let distance = min(travel, max(0, offset))
        let visible = height - distance
        let curve = 28 + 6 * distance / travel
        let shape = RoundedRectangle(cornerRadius: curve, style: .continuous)
        VStack(spacing: 0) {
            Capsule().fill(.primary.opacity(hovering ? 0.65 : 0.5))
                .frame(width: 28, height: 4)
                .frame(maxWidth: .infinity).frame(height: 16)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .overlay {
                    PanelGrip(
                        change: { translation = $0 },
                        release: { delta, click in
                            let threshold = min(120, travel * 0.25)
                            translation = 0
                            if click {
                                collapsed.toggle()
                            } else if abs(delta) > threshold {
                                collapsed = delta > 0
                            }
                        })
                }
                .accessibilityElement()
                .accessibilityLabel(collapsed ? T("展开航班列表", "Expand flights") : T("收起航班列表", "Collapse flights"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { collapsed.toggle() }
            header().frame(height: 36).padding(.horizontal, 15)
            content()
                .frame(height: max(0, height - 52), alignment: .top)
                .allowsHitTesting(!collapsed && translation == 0)
                .accessibilityHidden(collapsed)
        }
        .frame(height: visible, alignment: .top)
        .clipShape(shape)
        .contentShape(shape)
        .panel(curve)
        .shadow(color: .black.opacity(0.09), radius: 10, y: 3)
        .animation(translation == 0 ? spring : nil, value: distance)
    }
}

// Measure movement in window coordinates because the handle itself follows the pointer.
private struct PanelGrip: NSViewRepresentable {
    let change: (CGFloat) -> Void
    let release: (CGFloat, Bool) -> Void

    final class Handle: NSView {
        var grip: PanelGrip?
        var origin = CGPoint.zero
        var moved = false
        var scroll: CGFloat = 0
        var endScroll: DispatchWorkItem?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
        override func mouseDown(with event: NSEvent) {
            endScroll?.cancel()
            scroll = 0
            origin = event.locationInWindow
            moved = false
        }
        override func mouseDragged(with event: NSEvent) {
            let p = event.locationInWindow
            if hypot(p.x - origin.x, p.y - origin.y) >= 3 { moved = true }
            if moved { grip?.change(origin.y - p.y) }
        }
        override func mouseUp(with event: NSEvent) {
            let delta = origin.y - event.locationInWindow.y
            grip?.release(delta, !moved && abs(delta) < 3)
        }
        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            endScroll?.cancel()
            scroll += event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 16)
            grip?.change(scroll)
            let finish = DispatchWorkItem { [weak self] in
                guard let self else { return }
                grip?.release(scroll, false)
                scroll = 0
            }
            endScroll = finish
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: finish)
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.grip = self }
}
