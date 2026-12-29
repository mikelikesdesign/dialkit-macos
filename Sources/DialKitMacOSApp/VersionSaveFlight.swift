import AppKit
import SwiftUI
import DialkitmacOSVersionUI

/// Reports the real thumbnail slot in desktop coordinates, including scroll position.
struct VersionSlotReader: NSViewRepresentable {
    let onFrame: (CGRect) -> Void
    func makeNSView(context: Context) -> SlotView { SlotView() }
    func updateNSView(_ view: SlotView, context: Context) {
        view.onFrame = onFrame
        DispatchQueue.main.async { [weak view] in view?.report() }
    }
    final class SlotView: NSView {
        var onFrame: ((CGRect) -> Void)?
        private var lastFrame: CGRect?
        private var scrollObserver: NSObjectProtocol?
        private weak var observedClip: NSClipView?

        deinit {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }

        private func observeScrolling() {
            let clip = enclosingScrollView?.contentView
            guard clip !== observedClip else { return }
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            observedClip = clip
            scrollObserver = nil
            guard let clip else { return }
            clip.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
            ) { [weak self] _ in self?.report() }
        }
        override func layout() { super.layout(); report() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report() }
        func report() {
            observeScrolling()
            guard let window, bounds.width > 0, bounds.height > 0 else { return }
            let frame = window.convertToScreen(convert(bounds, to: nil))
            guard frame != lastFrame else { return }
            lastFrame = frame
            DispatchQueue.main.async { [weak self] in self?.onFrame?(frame) }
        }
    }
}

@MainActor
final class VersionSaveFlight {
    private var window: NSPanel?
    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel(); task = nil
        window?.orderOut(nil); window = nil
    }

    func start(data: Data, source: CGRect?, target: CGRect,
               onLanding: @escaping () -> Void, onComplete: @escaping () -> Void) {
        cancel()
        guard let preview = VersionPreviewDecoder.image(data) else { onComplete(); return }
        let image = NSImage(cgImage: preview, size: .zero)
        // A desktop app reports its content frame. Simulator apps have no desktop
        // coordinates; the inspector supplies a nearby preview as the fallback.
        let source = source ?? CGRect(x: target.midX - 180, y: target.maxY + 24,
                                      width: 360, height: 360 * image.size.height / max(1, image.size.width))
        let canvas = source.union(target).insetBy(dx: -80, dy: -100)
        func local(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX - canvas.minX, y: canvas.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        let state = FlightState()
        let view = FlightCanvas(state: state, image: image, source: local(source), target: local(target))
        let window = NSPanel(contentRect: canvas, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.ignoresMouseEvents = true; window.level = .floating
        window.collectionBehavior = [.transient, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        self.window = window
        task = Task { @MainActor [weak self] in
            withAnimation(.easeInOut(duration: 0.15)) { state.shutter = 1 }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            withAnimation(.easeIn(duration: 0.18)) { state.imageOpacity = 1 }
            withAnimation(VersionStyle.animation) { state.progress = 1 }
            do { try await Task.sleep(for: .milliseconds(112)) } catch { return }
            onLanding()
            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            onComplete()
            do { try await Task.sleep(for: .milliseconds(282)) } catch { return }
            self?.window?.orderOut(nil); self?.window = nil
        }
    }
}

@MainActor
private final class FlightState: ObservableObject {
    @Published var progress: CGFloat = 0
    @Published var shutter = 0.0
    @Published var imageOpacity = 0.0
}

private struct FlightCanvas: View {
    @ObservedObject var state: FlightState
    let image: NSImage
    let source: CGRect
    let target: CGRect
    var body: some View {
        Color.clear.overlay(alignment: .topLeading) {
            FlightImage(image: image, source: source, target: target, progress: state.progress,
                        shutter: state.shutter, imageOpacity: state.imageOpacity)
        }
    }
}

private struct FlightImage: View, Animatable {
    let image: NSImage
    let source: CGRect
    let target: CGRect
    var progress: CGFloat
    var shutter: Double
    var imageOpacity: Double
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<Double, Double>> {
        get { .init(progress, .init(shutter, imageOpacity)) }
        set { progress = newValue.first; shutter = newValue.second.first; imageOpacity = newValue.second.second }
    }
    var body: some View {
        let p = progress, q = 1 - p
        let middleY = target.midY + (target.midY < source.midY ? -50.0 : 50.0)
        let controlY = 2 * (middleY - 0.25 * source.midY - 0.25 * target.midY)
        let centerX = source.midX + (target.midX - source.midX) * p
        let centerY = q * q * source.midY + 2 * p * q * controlY + p * p * target.midY
        let swell = 1 + q * sin(.pi * p) * 0.06
        let width = max(1, (source.width + (target.width - source.width) * p) * swell)
        let height = max(1, (source.height + (target.height - source.height) * p) * swell)
        let radius = max(0, DialMetrics.thumbnailRadius * p)
        ZStack {
            Color.white.opacity(shutter)
            Image(nsImage: image).resizable().scaledToFill().opacity(imageOpacity)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .shadow(color: .black.opacity(0.3 * max(0, p)), radius: 10, y: 10)
        .offset(x: centerX - width / 2, y: centerY - height / 2)
    }
}
