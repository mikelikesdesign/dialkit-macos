import SwiftUI

/// Offset is in viewport widths, independent of window size.
struct TimelineViewport: Equatable {
    private(set) var scale = 1.0
    private(set) var offset = 0.0

    mutating func zoom(to proposed: Double, around x: Double) {
        let anchor = min(1, max(0, x))
        let fraction = (offset + anchor) / scale
        scale = min(16, max(1, proposed))
        offset = min(scale - 1, max(0, fraction * scale - anchor))
    }

    mutating func pan(by delta: Double) {
        offset = min(scale - 1, max(0, offset + delta))
    }

    mutating func reveal(_ fraction: Double) {
        let x = min(1, max(0, fraction)) * scale
        offset = max(x - 1, min(offset, x))
    }
}

struct TimelineWheel: NSViewRepresentable {
    @Binding var viewport: TimelineViewport

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) { view.viewport = $viewport }

    final class WheelView: NSView {
        var viewport: Binding<TimelineViewport>?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window == window,
                      let viewport = self.viewport, self.bounds.width > 0 else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.visibleRect.contains(point) else { return event }
                let factor = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
                if !event.modifierFlags.intersection([.command, .control]).isEmpty {
                    let multiplier = pow(2, -event.scrollingDeltaY * factor / 140)
                    var next = viewport.wrappedValue
                    next.zoom(to: next.scale * multiplier, around: point.x / self.bounds.width)
                    viewport.wrappedValue = next
                } else if viewport.wrappedValue.scale > 1, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
                    viewport.wrappedValue.pan(by: -event.scrollingDeltaX * factor / self.bounds.width)
                } else { return event }
                return nil
            }
        }
    }
}
