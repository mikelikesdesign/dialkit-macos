import DialkitmacOS
import DialkitmacOSProtocol
import SwiftUI

struct TimelineDock: View {
    let panels: [DialKitPanelSnapshot]
    @Binding var height: CGFloat
    let availableHeight: CGFloat
    @GestureState private var translation: CGFloat = 0
    @State private var contentHeight: CGFloat = .infinity

    static func clampedHeight(_ proposed: CGFloat, available: CGFloat) -> CGFloat {
        // Keep the inspector header, actions and version strip accessible.
        min(max(144, proposed), max(0, available - 132))
    }

    private func resized(by delta: CGFloat) -> CGFloat {
        let start = min(contentHeight, Self.clampedHeight(height, available: availableHeight))
        return Self.clampedHeight(start + delta, available: availableHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(DialTheme.border)
                .frame(width: 32, height: 3)
                .frame(maxWidth: .infinity).frame(height: 16)
                .contentShape(Rectangle())
                .focusable()
                .accessibilityLabel("Timeline dock height")
                .accessibilityValue("\(Int(resized(by: -translation))) points")
                .accessibilityAdjustableAction { direction in
                    height = resized(by: direction == .increment ? 20 : -20)
                }
                .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                    height = resized(by: key.key == .upArrow ? 20 : -20)
                    return .handled
                }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($translation) { drag, offset, _ in offset = drag.translation.height }
                    .onEnded { height = resized(by: -$0.translation.height) })
            sections
        }
        .frame(height: min(contentHeight, resized(by: -translation)))
        .background(DialTheme.panelBackground, in: .rect(cornerRadius: DialMetrics.panelRadius))
        .clipShape(.rect(cornerRadius: DialMetrics.panelRadius))
        .padding([.horizontal, .bottom], 8)
    }

    private var sections: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(panels) { panel in
                    if let timeline = panel.timeline {
                        if panel.id != panels.first?.id { Divider().padding(.vertical, 5) }
                        DialTimelineEditor(panel: panel, timeline: timeline)
                    }
                }
            }
            .padding([.horizontal, .bottom], DialMetrics.panelInset)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 + 16 }
        }
    }
}

private struct TimelineToolbar: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panel: DialKitPanelSnapshot
    let timeline: DialKitTimelineSnapshot
    let compact: Bool
    @Binding var viewport: TimelineViewport
    private var open: Bool { panel.isOpen != false }

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            Text(panel.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DialTheme.textRoot)
                .lineLimit(1)
                .padding(.leading, 3)
                .frame(maxWidth: open ? .infinity : (compact ? 64 : 112), alignment: .leading)
                .help(panel.name)
            if !open {
                DialTimelineScrubber(panelID: panel.id, timeline: timeline, overview: true)
                    .frame(minWidth: 30, maxWidth: .infinity).layoutPriority(-1)
            }
            HStack(spacing: 0) {
                Button {
                    service.command(timeline.isPlaying ? .pause : .play, panelID: panel.id)
                } label: {
                    Image(systemName: timeline.isPlaying ? "pause.fill" : "play.fill").frame(width: 30)
                }
                .help(timeline.isPlaying ? "Pause" : "Play")
                Rectangle().fill(DialTheme.rowLine).frame(width: 1, height: 30)
                Button {
                    viewport.pan(by: -viewport.offset)
                    service.command(.seek(0), panelID: panel.id)
                } label: {
                    Image(systemName: "backward.end.fill").frame(width: 30)
                }.accessibilityLabel("Rewind to start").help("Rewind to start")
            }
            .buttonStyle(VersionActionStyle(compact: true, height: 30))
            .background(DialTheme.quiet)
            .clipShape(.rect(cornerRadius: 7))
            versions
            SaveChangesButtons(panel: panel, disabled: service.versionOverviewPanelID == panel.id, inTimeline: true)
            Button { service.command(.reset(folder: nil), panelID: panel.id) } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 24, height: 30)
            }.accessibilityLabel("Reset timeline").help("Reset timeline to original values")
            Button { service.command(.setOpen(!open), panelID: panel.id) } label: {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: compact ? 19 : 20, height: 30)
            }.accessibilityLabel(open ? "Collapse timeline" : "Expand timeline")
                .help(open ? "Collapse timeline" : "Expand timeline")
        }
        .foregroundStyle(DialTheme.textMuted)
        .frame(height: 44)
    }

    private var versions: some View {
        Menu {
            Button(panel.baseVersionName ?? "V1") { service.clearActivePreset(panelID: panel.id) }
            ForEach(panel.presets) { item in
                Button(item.name) { service.loadPreset(panelID: panel.id, presetID: item.id) }
            }
            Button("New version") { service.savePreset(panelID: panel.id, name: "") }
            Divider()
            if let speed = panel.playbackSpeed {
                Button("Cycle playback speed (\(Int(speed * 100))%)") {
                    service.command(.cycleSpeed, panelID: panel.id)
                }
            }
            Menu("Zoom") {
                ForEach([1, 2, 4, 8, 16], id: \.self) { scale in
                    Button("\(scale)×") { viewport.zoom(to: Double(scale), around: 0.5) }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(panel.presets.first { $0.id == panel.activePresetID }?.name ?? panel.baseVersionName ?? "V1")
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(DialTheme.textPrimary)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 8)
            .frame(width: compact ? 53 : 78, height: 30)
            .background(DialTheme.quiet, in: .rect(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Timeline versions, speed and zoom")
        .help("Timeline versions, speed and zoom")
    }
}

/// The app owns the clock and model. Opening another panel doesn't stop the timeline.
struct DialTimelineEditor: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panel: DialKitPanelSnapshot
    let timeline: DialKitTimelineSnapshot
    private var panelID: UUID { panel.id }
    @State private var editing: String?
    @State private var viewport = TimelineViewport()
    @State private var collapsed = Set<String>()
    @State private var expandedTracks = Set<String>()
    @FocusState private var focusedClip: String?
    @State private var compact = true
    private var labelWidth: CGFloat { compact ? 86 : 112 }

    private func send(_ action: DialKitPanelCommand) {
        service.command(action, panelID: panelID)
    }

    private func update(_ key: String, _ clip: DialClip) {
        if let json = DialKitJSONValue(encoding: clip) {
            send(.editClip(name: key, clip: json))
        }
    }

    var body: some View {
        let clips = timeline.clips.decode(as: [String: DialClip].self) ?? [:]
        VStack(spacing: 0) {
            TimelineToolbar(panel: panel, timeline: timeline, compact: compact, viewport: $viewport)
            if panel.isOpen != false {
                tracks(clips)
            }
            if panel.isOpen != false, let key = editing, let clip = clips[key] {
                HStack {
                    Text(key).fontWeight(.semibold)
                    Spacer()
                    Button("Done") { focusedClip = key; editing = nil }
                }.padding(.horizontal, 8)
                ClipEditor(
                    name: key, panelID: panelID,
                    clip: Binding(
                        get: { clip }, set: { update(key, $0) }
                    )
                ).id(key)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width + 2 * DialMetrics.panelInset <= 440 } action: { compact = $0 }
        .onKeyPress(.escape) {
            guard let editing else { return .ignored }
            focusedClip = editing
            self.editing = nil
            return .handled
        }
        .font(.system(size: 13, weight: .medium))
        .buttonStyle(.plain)
    }

    private func tracks(_ clips: [String: DialClip]) -> some View {
        let groups = TimelineGroup.make(from: clips)
        return VStack(spacing: 0) {
            DialTimelineScrubber(panelID: panelID, timeline: timeline, viewport: $viewport)
                .padding(.leading, labelWidth)
            ForEach(groups) { group in
                if !group.id.isEmpty {
                    Button {
                        if !collapsed.insert(group.id).inserted { collapsed.remove(group.id) }
                    } label: {
                        HStack(spacing: 4) {
                            Text(group.id).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: collapsed.contains(group.id) ? "chevron.right" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(DialTheme.textSection)
                        .padding(.horizontal, 6).frame(width: labelWidth, height: 28)
                        .contentShape(Rectangle())
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !collapsed.contains(group.id) {
                    VStack(spacing: 0) {
                        ForEach(group.keys, id: \.self) { key in
                            if let clip = clips[key] {
                                clipRows(key, clip, group)
                            }
                        }
                    }
                    .background(DialTheme.surface)
                    .clipShape(.rect(cornerRadius: DialMetrics.rowRadius))
                }
            }
        }
        .overlay {
            GeometryReader { proxy in
                let width = proxy.size.width
                let x = width * (timeline.time / timeline.duration * viewport.scale - viewport.offset)
                if x >= 0, x <= width {
                    Rectangle().fill(DialTheme.textRoot)
                        .frame(width: 1.5).padding(.top, 14)
                        .offset(x: x - 0.75)
                    Text(String(format: "%.2f", timeline.time))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(width: 52, height: 18)
                        .foregroundStyle(DialTheme.panelBackground)
                        .background(DialTheme.textRoot, in: .rect(cornerRadius: 5))
                        .offset(x: max(0, min(width - 52, x - 26)), y: 5)
                }
            }.padding(.leading, labelWidth).allowsHitTesting(false)
        }
        .background(TimelineWheel(viewport: $viewport).padding(.leading, labelWidth))
    }

    @ViewBuilder
    private func clipRows(_ key: String, _ clip: DialClip, _ group: TimelineGroup) -> some View {
        let title = group.id.isEmpty ? key : String(key.dropFirst(group.id.count + 1))
        row(title, nested: false, grouped: !group.id.isEmpty) {
            ClipBar(panelID: panelID, name: key, duration: timeline.duration, clip: clip,
                    color: group.color, selected: editing == key,
                    update: { update(key, $0) }, edit: {
                if !clip.props.isEmpty, !expandedTracks.insert(key).inserted {
                    expandedTracks.remove(key)
                    if editing == key { editing = nil }
                } else { editing = key }
            }).focused($focusedClip, equals: key)
        }
        ForEach(expandedTracks.contains(key) ? clip.props.keys.sorted() : [], id: \.self) { property in
            if let track = clip.props[property] {
                row(property, nested: true, grouped: !group.id.isEmpty) {
                    ClipBar(panelID: panelID, name: key + "." + property, duration: timeline.duration,
                            clip: DialClip(at: clip.at + track.delay, transition: clip.transition, loop: clip.loop, steps: track.steps),
                            color: group.color, selected: false, update: { edited in
                        var next = clip
                        next.props[property]?.delay = max(0, edited.at - clip.at)
                        next.props[property]?.steps = edited.steps
                        update(key, next)
                    }, edit: { editing = key })
                }
            }
        }
    }

    private func row(_ title: String, nested: Bool, grouped: Bool, @ViewBuilder bar: @escaping () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(title).lineLimit(1)
                .font(.system(size: compact || nested ? 12 : 13, weight: .medium))
                .foregroundStyle(nested ? DialTheme.textMuted : DialTheme.textLabel)
                .padding(.leading, nested ? 23 : (compact ? 6 : 12))
                .padding(.trailing, compact ? 3 : 8)
                .frame(width: labelWidth, alignment: .leading).help(title)
            GeometryReader { proxy in
                bar()
                    .frame(width: proxy.size.width * viewport.scale)
                    .offset(x: -proxy.size.width * viewport.offset)
            }
            .frame(height: 22).clipped().contentShape(Rectangle())
            .overlay(alignment: .leading) {
                if grouped { Rectangle().fill(DialTheme.rowLine).frame(width: 1) }
            }
        }
        .frame(height: 30)
        .dialRowSeparator()
    }
}

struct TimelineGroup: Identifiable {
    let id: String
    let keys: [String]
    let color: Color

    static func make(from clips: [String: DialClip]) -> [Self] {
        let groups = Dictionary(grouping: clips.keys) { key in
            key.split(separator: ".").count > 1 ? String(key.prefix { $0 != "." }) : ""
        }
        // Web changes color after the second group heading. Ungrouped rows have no heading.
        let firstHeading = groups[""] == nil ? 0 : 1
        return groups.keys.sorted().enumerated().map { index, name in
            Self(id: name, keys: (groups[name] ?? []).sorted(),
                 color: index > firstHeading ? DialTheme.alternateClip : DialTheme.clip)
        }
    }
}

/// The same time boundaries drive hit testing, selection and divider placement.
struct TimelineStepLayout {
    let segments: [Range<Double>]

    init(clip: DialClip) {
        var elapsed = 0.0
        let duration = clip.length
        segments = clip.steps.map { step in
            let start = elapsed
            elapsed += step.length(inheriting: clip.transition)
            return (start / duration)..<(elapsed / duration)
        }
    }

    func index(at fraction: Double) -> Int? {
        segments.firstIndex { $0.contains(max(0, fraction)) } ?? segments.indices.last
    }
}

private struct ClipBar: View {
    let panelID: UUID
    let name: String
    let duration: Double
    let clip: DialClip
    let color: Color
    let selected: Bool
    let update: (DialClip) -> Void
    let edit: () -> Void
    @State private var start: DialClip?
    @State private var scale: Double?
    @State private var selectedStep: Int?
    @State private var presenting = false
    @Environment(\.isFocused) private var focused

    private func open(_ index: Int?) {
        guard let index, clip.steps.indices.contains(index) else { edit(); return }
        selectedStep = index
        presenting = true
    }

    var body: some View {
        let layout = TimelineStepLayout(clip: clip)
        GeometryReader { proxy in
            let pixels = max(1, proxy.size.width) / duration
            let width = max(14, clip.length * pixels)
            let index = selectedStep ?? 0
            let segment = layout.segments.indices.contains(index) ? layout.segments[index] : 0..<1
            let center = (segment.lowerBound + segment.upperBound) / 2
            if clip.loop, clip.props.isEmpty {
                loopPreview(pixels: pixels)
            }
            RoundedRectangle(cornerRadius: 5)
                .fill(color.opacity(clip.props.isEmpty ? 1 : 0.78))
                .frame(width: width, height: 22)
                .overlay(alignment: .leading) {
                    if clip.steps.isEmpty {
                        if width > 56 {
                            durationText(clip.length, approximate: clip.physicsTimed && clip.props.isEmpty)
                                .frame(width: width, alignment: .trailing)
                        }
                    } else {
                        HStack(spacing: 0) {
                            ForEach(clip.steps.indices, id: \.self) { i in
                                let part = layout.segments[i]
                                let span = width * (part.upperBound - part.lowerBound)
                                Rectangle().fill(Color.black.opacity(i == index && (focused || presenting) ? 0.12 : 0))
                                    .frame(width: span, height: 22)
                                    .overlay(alignment: .trailing) {
                                        if span > 52 {
                                            durationText(clip.steps[i].length(inheriting: clip.transition))
                                        }
                                    }
                            }
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: 5))
                .overlay {
                    if selected || presenting || focused {
                        RoundedRectangle(cornerRadius: 5).strokeBorder(DialTheme.textRoot, lineWidth: 1.5)
                    }
                }
            .overlay(alignment: .leading) {
                ForEach(clip.steps.indices.dropLast(), id: \.self) { i in
                    let boundary = layout.segments[i].upperBound * width
                    Rectangle().fill(.black.opacity(0.25)).frame(width: 1.5, height: 22)
                        .frame(width: 18, height: 22).contentShape(Rectangle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 2).onChanged { drag in
                                let old = start ?? clip
                                start = old
                                scale = scale ?? pixels
                                var next = old
                                guard old.steps.indices.contains(i), !(old.steps[i].transition ?? old.transition).isPhysics else { return }
                                next.steps[i].resize(to: old.steps[i].duration + drag.translation.width / (scale ?? pixels))
                                update(next)
                            }.onEnded { _ in
                                start = nil
                                scale = nil
                            }
                        )
                        .offset(x: boundary - 9)
                }
            }
            .contentShape(Rectangle())
            .focusable()
            .focusEffectDisabled()
            .accessibilityLabel(name)
            .accessibilityValue("\(Self.seconds(clip.at)) for \(Self.seconds(clip.length))")
            .help("\(name) · \(Self.seconds(clip.at)) for \(Self.seconds(clip.length))")
            .onKeyPress(keys: [.return, .space]) { _ in
                open(clip.steps.indices.contains(index) ? index : nil)
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                guard !clip.steps.isEmpty else { return .ignored }
                selectedStep = min(clip.steps.count - 1, max(0, index + (key.key == .leftArrow ? -1 : 1)))
                return .handled
            }
            .onTapGesture { point in open(layout.index(at: point.x / width)) }
            .popover(isPresented: $presenting, attachmentAnchor: .point(UnitPoint(x: center, y: 0.5))) {
                if clip.steps.indices.contains(index) {
                    stepPopover(index)
                }
            }
            .onChange(of: clip.steps.count) { _, _ in
                selectedStep = nil
                presenting = false
            }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(name)).onChanged { drag in
                    let old = start ?? clip
                    let factor = scale ?? pixels
                    start = old
                    scale = factor
                    var next = old
                    let x = drag.startLocation.x - old.at * factor
                    let delta = drag.translation.width / factor
                    let barWidth = max(14, old.length * factor)
                    let edge = min(10, barWidth / 3)
                    if !old.physicsTimed && x < edge {
                        next.at = max(0, min(old.at + old.length - 0.01, old.at + delta))
                        next.resize(to: old.at + old.length - next.at)
                    } else if !old.physicsTimed && x > barWidth - edge {
                        next.resize(to: old.length + delta)
                    } else {
                        next.at = max(0, old.at + delta)
                    }
                    update(next)
                }.onEnded { _ in
                    start = nil
                    scale = nil
                }
            )
            .offset(x: clip.at * pixels)
        }.coordinateSpace(name: name).frame(height: 22)
    }

    private static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2))) + "s"
    }

    private func durationText(_ seconds: Double, approximate: Bool = false) -> some View {
        Text((approximate ? "~" : "") + Self.seconds(seconds))
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(DialTheme.clipLabel)
            .lineLimit(1).padding(.horizontal, 8)
    }

    private func loopPreview(pixels: CGFloat) -> some View {
        Canvas { context, size in
            let period = clip.length * pixels
            guard period > 0 else { return }
            var x = (clip.at + clip.length) * pixels
            // Merge subpixel repeats so drawing cost is bounded by the viewport.
            while x < size.width {
                let rect = CGRect(x: x + 1, y: 0, width: max(1, period - 2), height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(DialTheme.alternateClip.opacity(0.18)))
                x += max(2, period)
            }
        }.allowsHitTesting(false)
    }

    private func stepPopover(_ index: Int) -> some View {
        let step = Binding(get: { clip.steps[index] }, set: { value in
            var next = clip
            next.steps[index] = value
            update(next)
        })
        return VStack(spacing: 8) {
            HStack {
                Text("\(name) · Step \(index + 1)").font(.headline).lineLimit(1)
                Spacer()
                Button("Edit clip") { presenting = false; edit() }
                Button("Done") { presenting = false }.keyboardShortcut(.defaultAction)
            }
            StepFields(index: index, step: step, inherited: clip.transition, panelID: panelID, path: name)
        }
        .frame(width: 308).padding(12)
        .focusEffectDisabled()
    }
}

private struct ClipEditor: View {
    let name: String
    let panelID: UUID
    @Binding var clip: DialClip
    @State private var curveOpen = true

    var body: some View {
        VStack(spacing: 6) {
            number("Start", $clip.at, minimum: 0)
            if clip.steps.isEmpty && clip.props.isEmpty {
                if clip.physicsTimed {
                    LabeledContent("Settling time", value: String(format: "≈ %.3f s", clip.length)).dialRow()
                } else {
                    number("Duration", Binding(get: { clip.duration }, set: { clip.resize(to: $0) }), minimum: 0.01)
                }
                endpoints("From", $clip.from)
                endpoints("To", $clip.to)
            } else if !clip.steps.isEmpty {
                endpoints("From", $clip.from)
                sequence($clip.steps)
            } else {
                ForEach(clip.props.keys.sorted(), id: \.self) { key in
                    if let current = clip.props[key] {
                        let track = Binding(get: { clip.props[key] ?? current }, set: { clip.props[key] = $0 })
                        Text(key).font(.headline)
                        number("Delay", track.delay, minimum: 0)
                        number("From", track.from)
                        sequence(track.steps)
                    }
                }
            }
            Toggle("Loop", isOn: $clip.loop).dialRow()
            ClipTransition(
                title: "Transition", panelID: panelID, path: name,
                value: Binding(
                    get: { clip.steps.isEmpty && clip.props.isEmpty ? clip.transition.retimed(to: clip.length) : clip.transition },
                    set: { transition in
                        var next = clip
                        if next.steps.isEmpty && next.props.isEmpty && !transition.isPhysics {
                            if !next.transition.isPhysics { next.duration = max(0.01, transition.timelineDuration) }
                            next.transition = transition.retimed(to: next.duration)
                        } else {
                            next.transition = transition
                        }
                        clip = next
                    }), expanded: $curveOpen)
        }
    }

    private func sequence(_ steps: Binding<[DialStep]>) -> some View {
        ForEach(steps.wrappedValue.indices, id: \.self) { index in
            StepFields(index: index, step: steps[index], inherited: clip.transition, panelID: panelID, path: name)
        }
    }
}

private struct StepFields: View {
    let index: Int
    @Binding var step: DialStep
    let inherited: DialTransition
    let panelID: UUID
    let path: String

    var body: some View {
        if (step.transition ?? inherited).isPhysics {
            LabeledContent("Settling time", value: String(format: "≈ %.3f s", step.length(inheriting: inherited))).dialRow()
        } else {
            number("Step duration", Binding(get: { step.duration }, set: { seconds in
                var next = step
                next.resize(to: seconds)
                step = next
            }), minimum: 0.01)
        }
        endpoints("To", $step.to)
        StepCurve(index: index, step: $step, inherited: inherited, panelID: panelID, path: path)
    }
}

private func number(_ title: String, _ value: Binding<Double>, minimum: Double = -1_000_000) -> some View {
    HStack {
        Text(title)
        Spacer()
        TextField(
            title,
            value: Binding(
                get: { value.wrappedValue },
                set: {
                    if $0.isFinite { value.wrappedValue = max(minimum, $0) }
                }), format: .number
        ).textFieldStyle(.plain).multilineTextAlignment(.trailing)
    }.dialRow()
}

private func endpoints(_ title: String, _ values: Binding<[String: Double]>) -> some View {
    ForEach(values.wrappedValue.keys.sorted(), id: \.self) { key in
        number(
            "\(title) · \(key)",
            Binding(get: { values.wrappedValue[key] ?? 0 }, set: { values.wrappedValue[key] = $0 })
        )
    }
}

private struct StepCurve: View {
    let index: Int
    @Binding var step: DialStep
    let inherited: DialTransition
    let panelID: UUID
    let path: String
    @State private var expanded = false

    var body: some View {
        ClipTransition(
            title: "Step \(index + 1) transition", panelID: panelID, path: "\(path).steps.\(index)",
            value: Binding(get: { (step.transition ?? inherited).retimed(to: step.duration) }, set: { curve in
                var next = step
                if !curve.isPhysics && !(step.transition ?? inherited).isPhysics {
                    next.duration = max(0.001, curve.timelineDuration)
                }
                next.transition = curve.retimed(to: next.duration)
                step = next
            }),
            expanded: $expanded)
    }
}

private struct ClipTransition: View {
    let title: String
    let panelID: UUID
    let path: String
    @Binding var value: DialTransition
    @Binding var expanded: Bool

    var body: some View {
        let transition = DialKitTransitionValue(value)
        DialTransitionControl(
            title: title, value: transition, source: .init(panelID: panelID, path: path),
            isExpanded: $expanded,
            onComponentChange: { component in
                if let next = component.applying(to: transition) { value = DialTransition(next) }
            }, onChange: { value = DialTransition($0) }
        )
    }
}

private struct DialTimelineScrubber: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panelID: UUID
    let timeline: DialKitTimelineSnapshot
    @Binding var viewport: TimelineViewport
    @State private var resume: Bool?
    @State private var initialZoom: TimelineViewport?
    let overview: Bool

    init(panelID: UUID, timeline: DialKitTimelineSnapshot, viewport: Binding<TimelineViewport> = .constant(.init()), overview: Bool = false) {
        self.overview = overview
        self.panelID = panelID
        self.timeline = timeline
        _viewport = viewport
    }

    private func send(_ action: DialKitPanelCommand) {
        service.command(action, panelID: panelID)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            Group {
                if overview {
                    let progress = width * min(1, timeline.time / timeline.duration)
                    Capsule().fill(DialTheme.quiet)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(DialTheme.textMuted.opacity(0.35)).frame(width: progress)
                            Rectangle().fill(DialTheme.textRoot).frame(width: 2).offset(x: progress - 1)
                        }
                        .clipShape(Capsule())
                        .frame(height: 8)
                } else {
                    ruler
                }
            }
                .frame(height: 28).contentShape(Rectangle())
                .focusable()
                .focusEffectDisabled()
                .accessibilityLabel("Playhead")
                .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end]) { press in
                    let dt = press.modifiers.contains(.shift) ? 0.1 : 0.001
                    switch press.key {
                    case .home: seek(0)
                    case .end: seek(timeline.duration)
                    case .leftArrow: seek(timeline.time - dt)
                    default: seek(timeline.time + dt)
                    }
                    return .handled
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { drag in
                        if !overview && (initialZoom != nil || (resume == nil && NSEvent.modifierFlags.contains(.option))) {
                            let original = initialZoom ?? viewport
                            initialZoom = original
                            var next = original
                            next.zoom(to: original.scale * pow(2, Double(drag.translation.width) / 100),
                                      around: drag.startLocation.x / width)
                            viewport = next
                            return
                        }
                        if NSEvent.modifierFlags.contains(.shift) { viewport = .init() }
                        if resume == nil {
                            resume = timeline.isPlaying
                            send(.pause)
                        }
                        let fraction = (viewport.offset + drag.location.x / width) / viewport.scale
                        send(.seek(min(1, max(0, fraction)) * timeline.duration))
                    }.onEnded { _ in
                        if resume == true { send(.play) }
                        resume = nil
                        initialZoom = nil
                    })
        }.frame(height: 28)
    }

    private var ruler: some View {
        Canvas { context, size in
            let pixels = size.width * viewport.scale / timeline.duration
            guard pixels.isFinite, pixels > 0 else { return }
            let steps: [Double] = [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5,
                                   1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
            let target = 140 / pixels
            let adaptive = steps.first { $0 >= target } ?? target
            let step = viewport.scale < 1.5 && timeline.duration >= 1 ? max(1, adaptive) : adaptive
            let spacing = step * pixels / 10
            guard spacing.isFinite, spacing > 0 else { return }
            let offset = size.width * viewport.offset
            let first = Int(floor(offset / spacing))
            let last = Int(ceil((offset + size.width) / spacing))
            for index in first...last {
                let x = CGFloat(index) * spacing - offset
                let major = index.isMultiple(of: 10)
                let medium = index.isMultiple(of: 5)
                let height: CGFloat = major ? 22 : medium ? 16 : 8
                let color = major ? DialTheme.textMuted : medium ? DialTheme.borderHover : DialTheme.border
                context.fill(Path(CGRect(x: x, y: size.height - height, width: 1, height: height)), with: .color(color))
                if major, x + 36 < size.width {
                    let time = Double(index / 10) * step
                    let label = step >= 1 && time < 86400
                        ? String(format: "%02d:%02d", Int(time) / 60, Int(time) % 60)
                        : String(format: "%.*fs", min(3, max(1, Int(ceil(-log10(step))))), time)
                    context.draw(Text(label).font(.system(size: 10)).monospacedDigit().foregroundStyle(DialTheme.textMuted),
                                 at: CGPoint(x: x + 4, y: 14), anchor: .leading)
                }
            }
        }
    }

    private func seek(_ time: Double) {
        viewport.reveal(time / timeline.duration)
        send(.seek(time))
    }
}
