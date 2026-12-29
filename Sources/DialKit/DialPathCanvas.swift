import DialkitmacOSCore
import SwiftUI

public extension View {
    /// Attach the inspector's Edit and Draw tools to this view's bounds.
    func dialPathCanvas<Model>(_ path: String, panel: DialPanelState<Model>) -> some View {
        overlay { ArtworkPathEditor(panel: panel, path: path).id(ObjectIdentifier(panel)) }
    }
}

private struct ArtworkPathEditor<Model: Codable & Equatable>: View {
    @ObservedObject var panel: DialPanelState<Model>
    let path: String
    @State private var owner = UUID()

    var body: some View {
        ZStack {
            if let tool = panel.pathCanvases[path], tool != .off,
               let (size, binding) = panel.pathControl(path) {
                DialPathCanvas(
                    value: Binding(get: binding.get, set: binding.set), size: size,
                    drawing: Binding(get: { tool == .draw }, set: { panel.setPathTool($0 ? .draw : .edit, for: path) }),
                    dismiss: { panel.setPathTool(.off, for: path) }
                )
                .id(panel.activePresetID)
                .shadow(color: .black.opacity(0.7), radius: 2)
            }
        }
        .onAppear { panel.registerCanvas(owner, for: path) }
        .onDisappear { panel.unregisterCanvas(owner, for: path) }
        .onChange(of: path) { old, new in
            panel.unregisterCanvas(owner, for: old)
            panel.registerCanvas(owner, for: new)
        }
    }
}

package struct DialPathCanvas: View {
    @Binding private var value: String
    private let size: CGSize
    @Binding private var drawing: Bool
    private let linked: Bool
    @State private var samples: [CGPoint] = []
    @State private var selected: Int?

    @State private var original: String?
    @State private var cancelled = false
    @State private var dragging: Int?
    @FocusState private var focused: Bool
    private let dismiss: (() -> Void)?

    package init(
        value: Binding<String>, size: CGSize = .init(width: 270, height: 134),
        drawing: Binding<Bool> = .constant(false), linked: Bool = true, dismiss: (() -> Void)? = nil
    ) {
        _value = value
        self.size = size
        _drawing = drawing
        self.linked = linked
        self.dismiss = dismiss
    }

    var path: DialPath { DialPath(value) ?? .standard(size: size) }

    package var body: some View {
        GeometryReader { proxy in
            let sx = max(0.001, proxy.size.width / max(1, size.width))
            let sy = max(0.001, proxy.size.height / max(1, size.height))
            let model = path
            let points = model.points.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
            Canvas { context, _ in
                if !samples.isEmpty {
                    var stroke = Path()
                    stroke.addLines(samples)
                    context.stroke(stroke, with: .color(.primary), lineWidth: 2)
                    return
                }
                var curve = Path()
                curve.move(to: points[0])
                for i in stride(from: 3, to: points.count, by: 3) {
                    curve.addCurve(to: points[i], control1: points[i - 2], control2: points[i - 1])
                    var handles = Path()
                    handles.addLines([points[i - 3], points[i - 2]])
                    handles.move(to: points[i - 1]); handles.addLine(to: points[i])
                    if !drawing { context.stroke(handles, with: .color(.secondary), lineWidth: 1) }
                }
                context.stroke(curve, with: .color(.primary), lineWidth: 2)
                if !drawing {
                    for (i, p) in points.enumerated() {
                        let r = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                        let shape = i % 3 == 0 ? Path(roundedRect: r, cornerRadius: 2) : Path(ellipseIn: r)
                        context.fill(shape, with: .color(.primary))
                        if focused && selected == i {
                            #if os(macOS)
                            context.fill(Path(ellipseIn: r.insetBy(dx: -3, dy: -3)), with: .color(.primary.opacity(0.15)))
                            #else
                            context.stroke(Path(ellipseIn: r.insetBy(dx: -3, dy: -3)), with: .color(.accentColor), lineWidth: 2)
                            #endif
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { p in
                guard !drawing, let i = nearest(p, points), i % 3 == 0 else { return }
                var next = model
                selected = nil
                next.remove(i)
                value = next.svg
            }
            .onTapGesture { p in
                guard !drawing else { return }
                focused = true
                selected = nearest(p, points)
                guard selected == nil else { return }
                var best = 14.0, t = 0.0
                for i in 1..<200 {
                    let fraction = Double(i) / 200
                    let q = model.point(at: fraction)
                    let d = hypot(q.x * sx - p.x, q.y * sy - p.y)
                    if d < best { best = d; t = fraction }
                }
                if t > 0 {
                    var next = model
                    selected = (Int(t * Double(points.count / 3)) + 1) * 3
                    next.insert(at: t)
                    value = next.svg
                }
            }
            .gesture(
                DragGesture(minimumDistance: 2).onChanged { gesture in
                    guard !cancelled else { return }
                    focused = true
                    if original == nil { original = value }
                    let p = gesture.location
                    if drawing {
                        let last = samples.last ?? gesture.startLocation
                        if samples.isEmpty { samples = [last] }
                        if hypot(last.x - p.x, last.y - p.y) >= 12 { samples.append(p) }
                    } else if let i = dragging ?? nearest(gesture.startLocation, points) {
                        dragging = i
                        selected = i
                        var next = model
                        next.move(i, to: .init(x: p.x / sx, y: p.y / sy), linked: linkHandles)
                        value = next.svg
                    }
                }.onEnded { gesture in
                    defer {
                        samples = []
                        cancelled = false
                        original = nil
                        dragging = nil
                    }
                    guard !cancelled else { return }
                    if drawing {
                        samples.append(gesture.location)
                        if let new = DialPath.stroke(samples.map { CGPoint(x: $0.x / sx, y: $0.y / sy) }) {
                            value = new.svg
                        }
                        drawing = false
                    }
                })
            .focusable()
            .focused($focused)
            #if os(macOS)
            .focusEffectDisabled()
            #endif
            .onAppear { if dismiss != nil { focused = true } }
            .onChange(of: drawing) { _, _ in selected = nil }
            .onKeyPress { key in handle(key, model: model) }
        }
    }

    private var linkHandles: Bool {
        #if os(macOS)
        linked && !NSEvent.modifierFlags.contains(.option)
        #else
        linked
        #endif
    }

    private func handle(_ press: KeyPress, model: DialPath) -> KeyPress.Result {
        if press.key == .escape {
            if let original {
                cancelled = true
                samples = []
                value = original
            } else if let dismiss { dismiss() }
            else { drawing = false; selected = nil }
            return .handled
        }
        guard !drawing, original == nil else { return .ignored }
        let i = selected ?? 0
        guard model.points.indices.contains(i) else { return .ignored }
        var next = model
        var point = model.points[i]
        let step = press.modifiers.contains(.shift) ? 10.0 : 1.0
        switch press.key {
        case .leftArrow: point.x -= step
        case .rightArrow: point.x += step
        case .upArrow: point.y -= step
        case .downArrow: point.y += step
        case .return:
            let count = model.points.count / 3
            let segment = min(count - 1, i / 3)
            next.insert(at: (Double(segment) + 0.5) / Double(count))
            selected = (segment + 1) * 3
        case .delete, .deleteForward:
            guard i % 3 == 0, model.points.count > 4 else { return .ignored }
            next.remove(i)
            selected = min(i, next.points.count - 1)
        default: return .ignored
        }
        if point != model.points[i] {
            selected = i
            next.move(i, to: point, linked: linked && !press.modifiers.contains(.option))
        }
        value = next.svg
        return .handled
    }

    private func nearest(_ point: CGPoint, _ points: [CGPoint]) -> Int? {
        var best = 18.0, result: Int?
        for (i, p) in points.enumerated() {
            let d = hypot(p.x - point.x, p.y - point.y)
            if d < best { best = d; result = i }
        }
        return result
    }
}
