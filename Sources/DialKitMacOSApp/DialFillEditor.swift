import DialkitmacOS
import SwiftUI

struct DialFillEditor: View {
    let title: String
    @Binding var value: String
    let allowGradient: Bool
    @State private var selection: DialFillSelection
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool
    @State private var draft: String
    @State private var invalid = false
    @State private var copied = false

    init(title: String, value: Binding<String>, allowGradient: Bool) {
        self.title = title
        self._value = value
        self.allowGradient = allowGradient
        let initial = DialFillSelection(value.wrappedValue)
        _selection = State(initialValue: initial)
        _draft = State(initialValue: initial.current)
    }

    private var mode: DialFill.Mode { selection.fill.mode }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DialFillPreview(css: selection.css)
                    .background(DialCheckerboard())
                    .frame(width: 42, height: 26)
                    .clipShape(.rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(DialTheme.border))
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
                Button("Done") {
                    if draft != selection.current && !commitDraft() {
                        typing = true
                        return
                    }
                    value = selection.css
                    dismiss()
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, DialMetrics.panelInset)
            ScrollView {
                VStack(spacing: 8) {
                    if allowGradient {
                        segments(DialFill.Mode.allCases, current: mode, label: { $0.rawValue.capitalized }) {
                            selection.switchMode($0)
                        }
                    }
                    if mode != .solid {
                        DialGradientRamp(selection: $selection)
                        if mode != .radial {
                            DialAngleRow(title: "Angle", step: 1, degrees: $selection.angle)
                        }
                        if mode != .linear {
                            let axes = ["X", "Y"].map { DialAxis(0...100, step: 1, unit: "%", label: $0) }
                            DialVectorRow(title: "Center", axes: axes, initialLink: nil, values: $selection.center)
                        }
                    }
                    DialColorField(selection: $selection).padding(.vertical, 4)
                    segments(DialOKLCH.Format.allCases, current: selection.format, label: { $0.rawValue }) {
                        selection.setFormat($0)
                    }
                    DialColorTracks(selection: $selection)
                    cssInput
                }
                .padding(.horizontal, DialMetrics.panelInset).padding(.bottom, DialMetrics.panelInset)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(DialTheme.textRoot)
        .onChange(of: selection.css) { _, new in
            value = new
            copied = false
        }
        .onChange(of: selection.current) { _, new in
            draft = new
            invalid = false
        }
        .presentationBackground(DialTheme.panelBackground)
        .focusEffectDisabled()
        .frame(width: 380, height: allowGradient ? 650 : 470)
    }

    private func segments<Item: Hashable>(_ items: [Item], current: Item,
                                           label: @escaping (Item) -> String, select: @escaping (Item) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                Button {
                    typing = false
                    select(item)
                } label: {
                    Text(label(item))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(item == current ? DialTheme.textRoot : DialTheme.textLabel)
                        .frame(maxWidth: .infinity, minHeight: DialMetrics.fieldHeight)
                        .background(item == current ? DialTheme.surfaceActive : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == current ? .isSelected : [])
            }
        }
        .padding(DialMetrics.fieldInset)
        .background(DialRowBackground())
    }

    private var cssInput: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                DialFillPreview(css: selection.current)
                    .background(DialCheckerboard())
                    .frame(width: 22, height: 22)
                    .clipShape(.rect(cornerRadius: 5))
                TextField("CSS color", text: $draft, axis: .vertical)
                    .lineLimit(1...2)
                    .font(DialMetrics.readout)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .focused($typing)
                    .accessibilityLabel("CSS color")
                    .onChange(of: draft) {
                        invalid = false
                        if draft.hasSuffix("\n") {
                            draft.removeLast()
                            typing = !commitDraft()
                        }
                    }
                    .onSubmit { typing = !commitDraft() }
                    .onChange(of: typing) { _, active in
                        if !active && draft != selection.current { _ = commitDraft() }
                    }
                if typing {
                    Button {
                        draft = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 36, height: 42)
                    }
                    .buttonStyle(.plain).foregroundStyle(DialTheme.textLabel)
                    .accessibilityLabel("Clear CSS")
                } else {
                    Button {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(selection.css, forType: .string)
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 36, height: 42)
                    }
                    .buttonStyle(.plain).foregroundStyle(DialTheme.textLabel)
                    .accessibilityLabel("Copy fill CSS")
                }
            }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { copied = false }
            }
            .padding(.leading, 10).padding(.trailing, 3)
            .background(DialRowBackground(cornerRadius: 8))
            if invalid {
                Text(allowGradient ? "Enter a CSS color or gradient." : "Enter a solid CSS color.")
                    .font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func commitDraft() -> Bool {
        invalid = !selection.accept(draft, allowGradient: allowGradient)
        if !invalid { draft = selection.current }
        return !invalid
    }
}

private struct DialGradientRamp: View {
    @Binding var selection: DialFillSelection
    @GestureState private var start: Double?

    var body: some View {
        HStack(spacing: 4) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let stops = selection.fill.stops
                let gradient = Gradient(stops: stops.map {
                    .init(color: dialColor(from: $0.color) ?? .clear, location: $0.position)
                })
                ZStack(alignment: .leading) {
                    LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing)
                        .background(DialCheckerboard())
                        .frame(height: 20).clipShape(.rect(cornerRadius: 5))
                        .contentShape(Rectangle().inset(by: -8))
                        .onTapGesture { point in selection.insert(at: (point.x / width * 100).rounded() / 100) }
                    ForEach(stops.indices, id: \.self) { index in
                        handle(index: index, stop: stops[index], width: width)
                    }
                }
                .frame(height: 44)
            }
            .padding(.horizontal, 12)
            Button { selection.insert() } label: {
                Image(systemName: "plus").frame(width: 38, height: 40)
                    .background(DialRowBackground(cornerRadius: 8))
            }
            .accessibilityLabel("Add color stop")
            Button { selection.remove() } label: {
                Image(systemName: "trash").frame(width: 38, height: 40)
                    .background(DialRowBackground(cornerRadius: 8))
            }
            .disabled(selection.fill.stops.count <= 2)
            .opacity(selection.fill.stops.count <= 2 ? 0.35 : 1)
            .accessibilityLabel("Remove color stop")
        }
        .buttonStyle(.plain)
        .frame(height: 44)
    }

    private func handle(index: Int, stop: DialFill.Stop, width: CGFloat) -> some View {
        let active = index == selection.selected
        return Circle().fill(dialColor(from: stop.color) ?? .clear)
            .background(DialCheckerboard().clipShape(Circle()))
            .frame(width: 22, height: 22)
            .overlay(Circle().stroke(.white, lineWidth: active ? 3 : 1))
            .shadow(color: .black.opacity(0.42), radius: 3, y: 1)
            .frame(width: 34, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { drag in
                selection.select(index)
                if abs(drag.translation.width) > 1 {
                    let pos = (start ?? stop.position) + drag.translation.width / width
                    selection.move(to: (pos * 100).rounded() / 100)
                }
            }.updating($start) { _, origin, _ in
                if origin == nil { origin = stop.position }
            })
            .overlay(alignment: .top) {
                if active && start != nil {
                    Text(percentLabel(stop.position))
                        .monospacedDigit()
                        .foregroundStyle(DialTheme.panelBackground)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(DialTheme.textRoot, in: .rect(cornerRadius: 6))
                        .fixedSize().offset(y: -26)
                        .allowsHitTesting(false)
                }
            }
            .offset(x: width * stop.position - 17)
            .zIndex(active ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Stop \(index + 1) position")
            .accessibilityValue(percentLabel(stop.position))
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityAction { selection.select(index) }
            .accessibilityAdjustableAction { direction in
                selection.select(index)
                selection.move(to: stop.position + (direction == .increment ? 0.01 : -0.01))
            }
            .focusable()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .delete, .deleteForward, .space]) { press in
                selection.select(index)
                if press.key == .delete || press.key == .deleteForward {
                    selection.remove()
                } else if press.key != .space {
                    let step = press.modifiers.contains(.shift) ? 0.1 : 0.01
                    selection.move(to: stop.position + (press.key == .rightArrow ? step : -step))
                }
                return .handled
            }
    }

    private func percentLabel(_ position: Double) -> String {
        "\(Int((position * 100).rounded()))%"
    }
}
