import DialkitmacOS
import DialkitmacOSProtocol
import SwiftUI

extension View {
    func dialRow(trailing: CGFloat = DialMetrics.rowInset) -> some View {
        self.font(.system(size: 13, weight: .medium))
            .foregroundStyle(DialTheme.textLabel)
            .buttonStyle(.plain)
            .padding(.leading, DialMetrics.rowInset)
            .padding(.trailing, trailing)
            .frame(maxWidth: .infinity, minHeight: DialMetrics.rowHeight)
            .background(DialRowBackground())
    }
}

enum DialKeyAdjustment {
    static func anchor(_ value: String, key: KeyEquivalent) -> String {
        guard let i = DialAnchors.positions.firstIndex(of: value) else { return value }
        var x = i % 3, y = i / 3
        switch key {
        case .leftArrow: x = max(0, x - 1)
        case .rightArrow: x = min(2, x + 1)
        case .upArrow: y = max(0, y - 1)
        case .downArrow: y = min(2, y + 1)
        case .home: return "top left"
        case .end: return "bottom right"
        default: return value
        }
        return DialAnchors.positions[y * 3 + x]
    }

    static func endpoint(_ values: [Double], index: Int, axis: DialAxis, proposed: Double) -> [Double] {
        guard values.count == 2, values.indices.contains(index) else { return values }
        let next = axis.snap(proposed)
        return index == 0 ? [min(next, values[1]), values[1]] : [values[0], max(next, values[0])]
    }
}

private struct DialScrubbableNumber<Value>: View {
    @FocusState private var focused: Bool
    let label: String
    let value: Value
    let unit: String
    let formatted: String
    let parse: (String) -> Value?
    let adjusted: (Value, Int) -> Value
    let set: (Value) -> Void
    @State private var typing = false
    @State private var draft = ""
    @State private var start: Value?

    init(label: String, value: Double, step: Double, unit: String = "", set: @escaping (Double) -> Void) where Value == Double {
        self.label = label
        self.value = value
        self.unit = unit
        self.formatted = dialFormattedNumber(value, step: step)
        self.parse = DialNumber.parse
        self.adjusted = { $0 + Double($1) * step }
        self.set = set
    }

    init(label: String, value: Int, axis: DialIntegerAxis, unit: String, set: @escaping (Int) -> Void) where Value == Int {
        self.label = label
        self.value = value
        self.unit = unit
        self.formatted = String(value)
        self.parse = { Int($0.trimmingCharacters(in: .whitespaces)).map(axis.snap) }
        self.adjusted = axis.adjusted
        self.set = set
    }

    var body: some View {
        if typing {
            DialInlineNumberTextField(text: $draft, onCommit: commit, onBlur: commit, onCancel: { typing = false })
                .frame(width: 52, height: DialMetrics.fieldHeight)
        } else {
            Text(formatted + unit)
                .font(DialMetrics.readout).lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 26, minHeight: DialMetrics.fieldHeight)
                .contentShape(Rectangle())
                .focusable().focused($focused).focusEffectDisabled()
                .background(.primary.opacity(focused ? 0.09 : 0), in: .rect(cornerRadius: 5))
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    let direction = press.key == .leftArrow || press.key == .downArrow ? -1 : 1
                    set(adjusted(value, direction * (press.modifiers.contains(.shift) ? 10 : 1)))
                    return .handled
                }
                .onKeyPress(.return) { beginEditing(); return .handled }
                .onTapGesture(perform: beginEditing)
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global).onChanged { drag in
                    let initial = start ?? value
                    start = initial
                    if let steps = Int(exactly: (drag.translation.width / 3).rounded()) {
                        set(adjusted(initial, steps))
                    }
                }.onEnded { _ in start = nil })
                .help("Click to type or drag to scrub")
                .accessibilityLabel(label)
                .accessibilityValue(formatted + unit)
                .accessibilityAdjustableAction { set(adjusted(value, $0 == .increment ? 1 : -1)) }
        }
    }

    private func beginEditing() {
        draft = formatted
        typing = true
    }

    private func commit() {
        if let value = parse(draft) { set(value) }
        typing = false
    }
}

struct DialRangeRow: View {
    let title: String
    let axis: DialAxis
    @Binding var values: [Double]
    @State private var start: [Double]?
    @FocusState private var focusedHandle: Int?

    private func setEndpoint(_ i: Int, _ proposed: Double) {
        values = DialKeyAdjustment.endpoint(values, index: i, axis: axis, proposed: proposed)
    }

    private func handle(_ i: Int) -> some View {
        Capsule().frame(width: 6, height: 18)
            .overlay { Capsule().fill(.primary.opacity(focusedHandle == i ? 0.18 : 0)).padding(-4) }
            .focusable().focused($focusedHandle, equals: i).focusEffectDisabled()
            .accessibilityLabel(title + (i == 0 ? " start" : " end"))
            .accessibilityValue(dialFormattedNumber(values[i], step: axis.step) + (axis.unit ?? ""))
            .accessibilityAdjustableAction { setEndpoint(i, values[i] + ($0 == .increment ? axis.step : -axis.step)) }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
                switch press.key {
                case .home: setEndpoint(i, axis.range.lowerBound)
                case .end: setEndpoint(i, axis.range.upperBound)
                default:
                    let sign = press.key == .leftArrow || press.key == .downArrow ? -1.0 : 1.0
                    setEndpoint(i, values[i] + sign * axis.step * (press.modifiers.contains(.shift) ? 10 : 1))
                }
                return .handled
            }
    }

    var body: some View {
        if values.count == 2 {
            VStack(spacing: 0) {
                HStack {
                    Text(title)
                    Spacer()
                    ForEach(0..<2, id: \.self) { i in
                        if i == 1 { Text("–").opacity(0.6) }
                        DialScrubbableNumber(
                            label: title + (i == 0 ? " start" : " end"), value: values[i], step: axis.step,
                            unit: axis.unit ?? ""
                        ) {
                            setEndpoint(i, $0)
                        }
                    }
                }
                GeometryReader { proxy in
                    let width = max(1, proxy.size.width)
                    let low = axis.range.lowerBound
                    let span = max(0.000001, axis.range.upperBound - low)
                    let left = (values[0] - low) / span * width
                    let right = (values[1] - low) / span * width
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.12)).frame(height: 4)
                        Capsule().frame(width: max(0, right - left), height: 4).offset(x: left)
                        ForEach(0..<2, id: \.self) { i in
                            handle(i).offset(x: (i == 0 ? left : right) - 3)
                        }
                    }
                    .frame(height: 26).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { drag in
                            let original = start ?? values
                            start = original
                            let p = low + drag.startLocation.x / width * span
                            let v = low + drag.location.x / width * span
                            if min(p - original[0], original[1] - p) * width / span > 12 {
                                let shift = min(axis.range.upperBound - original[1], max(low - original[0], v - p))
                                values = original.map { $0 + shift }
                            } else if p < (original[0] + original[1]) / 2 {
                                focusedHandle = 0
                                values = [min(v, original[1]), original[1]]
                            } else {
                                focusedHandle = 1
                                values = [original[0], max(v, original[0])]
                            }
                        }.onEnded { _ in start = nil })
                }.frame(height: 30)
            }.dialRow()
        }
    }
}

struct DialAngleRow: View {
    let title: String
    let step: Double
    @Binding var degrees: Double
    var body: some View {
        HStack(spacing: 10) {
            Text(title)
            Spacer()
            DialScrubbableNumber(label: title, value: degrees, step: step, unit: "°") { degrees = $0 }
            Circle().fill(DialTheme.surface)
                .overlay { Capsule().frame(width: 2, height: 8).offset(y: -5).rotationEffect(.degrees(degrees)) }
                .frame(width: 24, height: 24).frame(width: 36, height: 36)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let angle = atan2(drag.location.x - 18, 18 - drag.location.y) * 180 / .pi
                    degrees = NSEvent.modifierFlags.contains(.shift) ? (angle / 15).rounded() * 15 : angle
                })
                .help("Drag to turn. Hold Shift to snap to 15°.")
        }.dialRow(trailing: 0)
    }
}

struct DialVectorRow: View {
    let title: String
    let axes: [DialAxis]
    let initialLink: Bool?
    @Binding var values: [Double]
    @State private var link: Bool?

    var body: some View {
        let linked = link ?? initialLink ?? false
        HStack(spacing: 3) {
            Text(title).lineLimit(1).frame(minWidth: 26, alignment: .leading)
            Spacer(minLength: 0)
            if initialLink != nil {
                Button {
                    link = !linked
                } label: {
                    Image(systemName: linked ? "link" : "link.badge.plus").opacity(linked ? 1 : 0.5)
                        .frame(width: DialMetrics.fieldHeight, height: DialMetrics.fieldHeight)
                }.accessibilityLabel(linked ? "Unlink axes" : "Link axes")
            }
            ForEach(0..<min(4, axes.count, values.count), id: \.self) { i in
                let axis = axes[i]
                let name = axis.label ?? ["X", "Y", "Z", "W"][i]
                HStack(spacing: 2) {
                    Text(name).font(.system(size: 10)).lineLimit(1).foregroundStyle(DialTheme.textMuted)
                    DialScrubbableNumber(label: "\(title) \(name)", value: values[i], step: axis.step) { number in
                        values = dialLinkedVector(values, index: i, value: axis.snap(number), linked: linked)
                    }
                }
                .padding(.horizontal, 4)
                .frame(minWidth: 33, maxWidth: 64)
                .background(DialRowBackground(cornerRadius: 6))
            }
        }.dialRow(trailing: DialMetrics.fieldInset)
    }
}

struct DialIntegerRow: View {
    let title: String
    let axis: DialAxis
    let seed: Bool
    @Binding var value: Int
    var body: some View {
        HStack(spacing: 3) {
            Text(title)
            Spacer()
            if !seed { stepButton(-1) }
            DialScrubbableNumber(label: title, value: value, axis: axis.integers, unit: axis.unit ?? "") { value = $0 }
            .padding(.horizontal, 6).background(DialRowBackground(cornerRadius: 6))
            if seed {
                Button {
                    value = axis.integers.roll(excluding: value)
                } label: {
                    Image(systemName: "dice").frame(width: DialMetrics.fieldHeight, height: DialMetrics.fieldHeight)
                    .background(DialRowBackground(cornerRadius: 6))
                }
                .accessibilityLabel("Roll \(title)")
            } else {
                stepButton(1)
            }
        }.dialRow(trailing: DialMetrics.fieldInset)
    }

    private func stepButton(_ direction: Int) -> some View {
        Button {
            value = axis.integers.adjusted(value, steps: direction)
        } label: {
            Image(systemName: direction < 0 ? "minus" : "plus").frame(width: DialMetrics.fieldHeight, height: DialMetrics.fieldHeight)
                    .background(DialRowBackground(cornerRadius: 6))
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel((direction < 0 ? "Decrease " : "Increase ") + title)
    }
}

struct DialAnchorRow: View {
    @State private var start: String?
    @State private var cancelled = false
    @FocusState private var focused: Bool
    let title: String
    @Binding var value: String
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(0..<3, id: \.self) { y in
                    GridRow {
                        ForEach(0..<3, id: \.self) { x in
                            let name = DialAnchors.positions[y * 3 + x]
                            Circle().frame(width: name == value ? 8 : 5)
                                .opacity(name == value ? 1 : 0.35).frame(width: 12, height: 12)
                                .accessibilityLabel(name).accessibilityAction { value = name }
                        }
                    }
                }
            }.contentShape(Rectangle())
                .focusable().focused($focused).focusEffectDisabled()
                .background(.primary.opacity(focused ? 0.07 : 0), in: .rect(cornerRadius: 6))
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
                    value = DialKeyAdjustment.anchor(value, key: press.key)
                    return .handled
                }
                .onKeyPress(.escape) {
                    guard let start else { return .ignored }
                    cancelled = true
                    value = start
                    return .handled
                }
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        guard !cancelled else { return }
                        focused = true
                        if start == nil { start = value }
                        let x = min(2, max(0, Int(drag.location.x / 12)))
                        let y = min(2, max(0, Int(drag.location.y / 12)))
                        value = DialAnchors.positions[y * 3 + x]
                    }.onEnded { _ in start = nil; cancelled = false })
        }.dialRow(trailing: DialMetrics.fieldInset).accessibilityValue(value.capitalized)
    }
}

struct DialPadRow: View {
    @State private var cancelled = false
    @FocusState private var focused: Bool
    let title: String
    let x, y: DialAxis
    let initial: CGPoint
    @State private var start: CGPoint?
    @Binding var value: CGPoint
    var body: some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(1)
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                field(x, label: x.label ?? "X", number: $value.x)
                field(y, label: y.label ?? "Y", number: $value.y)
            }
            GeometryReader { proxy in
                let w = max(proxy.size.width, 1), h = max(proxy.size.height, 1)
                let dx = max(0.000001, x.range.upperBound - x.range.lowerBound)
                let dy = max(0.000001, y.range.upperBound - y.range.lowerBound)
                ZStack {
                    Canvas { context, _ in
                        var grid = Path()
                        for i in 0...8 {
                            let u = Double(i) / 8
                            grid.move(to: .init(x: u * w, y: 0)); grid.addLine(to: .init(x: u * w, y: h))
                            grid.move(to: .init(x: 0, y: u * h)); grid.addLine(to: .init(x: w, y: u * h))
                        }
                        context.stroke(grid, with: .color(.primary.opacity(0.16)))
                    }
                    Circle().frame(width: 10, height: 10)
                        .overlay { Circle().fill(.primary.opacity(focused ? 0.2 : 0)).padding(-4) }
                        .position(x: (value.x - x.range.lowerBound) / dx * w, y: (y.range.upperBound - value.y) / dy * h)
                }.contentShape(Rectangle())
                    .onTapGesture(count: 2) { value = initial }
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { drag in
                            guard !cancelled else { return }
                            focused = true
                            let origin = start ?? value
                            start = origin
                            let u = drag.location.x / w, v = drag.location.y / h
                            let a = (u * 8).rounded() / 8, b = (v * 8).rounded() / 8
                            let near = hypot((a - u) * w, (b - v) * h) < min(w, h) / 24
                            var point = CGPoint(
                                x: x.range.lowerBound + dx * (near ? a : u), y: y.range.upperBound - dy * (near ? b : v))
                            if NSEvent.modifierFlags.contains(.shift) {
                                if abs(drag.translation.width) >= abs(drag.translation.height) { point.y = origin.y }
                                else { point.x = origin.x }
                            }
                            value = point
                        }.onEnded { _ in start = nil; cancelled = false })
            }.padding(8).frame(width: 60, height: 60)
                .background(DialRowBackground(cornerRadius: 6))
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(.escape) {
                    guard let start else { return .ignored }
                    cancelled = true
                    value = start
                    return .handled
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home]) { press in
                    let n = press.modifiers.contains(.shift) ? 10.0 : 1.0
                    switch press.key {
                    case .home: value = initial
                    case .leftArrow: value.x -= x.step * n
                    case .rightArrow: value.x += x.step * n
                    case .downArrow: value.y -= y.step * n
                    default: value.y += y.step * n
                    }
                    return .handled
                }
        }.padding(.vertical, 6).dialRow(trailing: 6)
    }

    private func field(_ axis: DialAxis, label: String, number: Binding<CGFloat>) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 10)).foregroundStyle(DialTheme.textMuted).lineLimit(1)
            DialScrubbableNumber(label: label, value: number.wrappedValue, step: axis.step) { number.wrappedValue = $0 }
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.horizontal, 7).frame(height: 28)
        .background(DialRowBackground(cornerRadius: 6))
    }
}

struct DialProgressRow: View {
    let title: String
    let source: DialSliderValueSource
    @EnvironmentObject private var service: DialKitInspectorService
    let duration: Double
    let loop: Bool
    @Binding var value: Double
    @State private var playing = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 0) {
            DialSliderRow(title: title, value: DialProgressScale.percent(value),
                          range: 0...100, step: 0.1, unit: "%", source: source) {
                playing = false
                value = DialProgressScale.fraction($0)
            }
            Button {
                if !playing && value >= 1 { value = 0 }
                playing.toggle()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 13))
                    .frame(width: 36, height: 36).background(DialRowBackground())
                    .overlay(alignment: .leading) { DialTheme.rowLine.frame(width: 1) }
            }.buttonStyle(.plain).accessibilityLabel((playing ? "Pause " : "Play ") + title)
        }
        .onChange(of: enabled) { if !enabled { playing = false } }
        .task(id: playing) {
            guard playing else { return }
            var position = value >= 1 ? 0 : value
            var time = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                position += (now - time) * (service.snapshot?.panels.first?.playbackSpeed ?? 1) / duration
                time = now
                if loop { position.formTruncatingRemainder(dividingBy: 1) }
                value = min(1, position)
                if position >= 1 { playing = false; break }
            }
        }
    }
}

struct DialMonitorRow: View {
    let title: String
    let panelID: UUID
    let path: String
    let range: ClosedRange<Double>?
    let interval: Int
    let decimals: Int
    let unit: String
    @EnvironmentObject private var service: DialKitInspectorService
    @State private var samples = [Double]()
    @State private var inViewport = false

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(String(format: "%.*f", decimals, samples.last ?? 0) + unit).font(DialMetrics.readout)
        }
        .foregroundStyle(DialTheme.textPrimary)
        .dialRow()
        .background {
            Canvas { context, size in
                let low = range?.lowerBound ?? samples.min() ?? 0
                let high = range?.upperBound ?? samples.max() ?? 1
                var path = Path()
                for (i, v) in samples.enumerated() {
                    let fraction = high == low ? 0.5 : min(1, max(0, (v - low) / (high - low)))
                    let p = CGPoint(x: Double(60 - samples.count + i) / 59 * size.width, y: (1 - fraction) * size.height)
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                context.stroke(path, with: .color(.primary.opacity(0.8)), lineWidth: 1.5)
            }.opacity(0.6).allowsHitTesting(false)
        }
            .background {
                GeometryReader { proxy in
                    let frame = CGRect(origin: .zero, size: proxy.size)
                    let intersects = proxy.bounds(of: .scrollView)?.intersects(frame) ?? true
                    Color.clear.onChange(of: intersects, initial: true) { _, inside in inViewport = inside }
                }
            }
            .onReceive(service.samples) { id, key, sample in
                guard id == panelID, key == path else { return }
                samples = Array(samples.suffix(59)) + [sample]
            }
            .task(id: inViewport) {
                guard inViewport else { return }
                while !Task.isCancelled {
                    service.sample(panelID: panelID, path: path)
                    do { try await Task.sleep(for: .milliseconds(interval)) } catch { return }
                }
            }
    }
}
