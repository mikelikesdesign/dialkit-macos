import DialkitmacOS
import DialkitmacOSProtocol
import SwiftUI

/// A separate window keeps the parameter panel usable during playback.
struct TimelineWindow: View {
    @EnvironmentObject private var service: DialKitInspectorService

    var body: some View {
        let panels = service.snapshot?.panels.filter { ($0.timeline?.duration ?? 0) > 0 } ?? []
        ScrollView {
            VStack(spacing: 14) {
                ForEach(panels) { panel in
                    if let timeline = panel.timeline {
                        VStack(spacing: 8) {
                            HStack {
                                Button {
                                    service.command(.setOpen(panel.isOpen == false), panelID: panel.id)
                                } label: {
                                    Label(panel.name, systemImage: panel.isOpen == false ? "chevron.right" : "chevron.down")
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain).font(.headline)
                                Spacer()
                                DialPanelTools(panelID: panel.id, speed: panel.playbackSpeed, showTools: false)
                                Menu {
                                    Button(panel.baseVersionName ?? "V1") { service.clearActivePreset(panelID: panel.id) }
                                    ForEach(panel.presets) { item in
                                        Button(item.name) { service.loadPreset(panelID: panel.id, presetID: item.id) }
                                    }
                                    Divider()
                                    Button("New version") { service.savePreset(panelID: panel.id, name: "") }
                                } label: {
                                    Text(panel.presets.first { $0.id == panel.activePresetID }?.name ?? panel.baseVersionName ?? "V1")
                                }.frame(maxWidth: 108)
                            }
                            if panel.isOpen == false {
                                DialTimelineScrubber(panelID: panel.id, timeline: timeline)
                                    .coordinateSpace(name: panel.id)
                            } else {
                                DialTimelineEditor(panelID: panel.id, timeline: timeline)
                                SaveChangesButtons(panel: panel, disabled: service.versionOverviewPanelID == panel.id)
                                    .frame(maxWidth: 300)
                            }
                        }.padding(12).background(.primary.opacity(0.04), in: .rect(cornerRadius: 12))
                    }
                }
            }.padding()
        }
        .background(DialTheme.panelBackground)
        .overlay {
            if panels.isEmpty { ContentUnavailableView("No timelines connected", systemImage: "clock") }
        }
        .focusEffectDisabled()
    }
}

/// The app owns the clock and model. Opening another panel doesn't stop the timeline.
struct DialTimelineEditor: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panelID: UUID
    let timeline: DialKitTimelineSnapshot
    @State private var editing: String?
    @State private var viewport = TimelineViewport()
    @State private var collapsed = Set<String>()
    @State private var expandedTracks = Set<String>()
    @FocusState private var focusedClip: String?
    @State private var trackHeight: CGFloat = 280
    @State private var startHeight: CGFloat?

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
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    send(timeline.isPlaying ? .pause : .play)
                } label: {
                    Image(systemName: timeline.isPlaying ? "pause.fill" : "play.fill").frame(width: 26, height: 32)
                }.help(timeline.isPlaying ? "Pause" : "Play")
                Button {
                    send(.replay)
                } label: {
                    Image(systemName: "backward.end.fill").frame(width: 26, height: 32)
                }.help("Replay")
                Text(String(format: "%.3fs / %.2fs", timeline.time, timeline.duration)).monospacedDigit()
                Spacer()
                Button {
                    viewport.zoom(to: viewport.scale >= 8 ? 1 : viewport.scale * 2, around: 0.5)
                } label: {
                    Text(String(format: "%.0f×", viewport.scale)).frame(width: 32, height: 32)
                }.help("Timeline zoom")
            }.dialRow()

            let rows = clips.reduce(0) { $0 + 1 + (expandedTracks.contains($1.key) ? $1.value.props.count : 0) }
            let groups = Set(clips.keys.filter { $0.contains(".") }.map { $0.prefix { $0 != "." } })
            let contentHeight = CGFloat(64 + 42 * rows + 26 * groups.count)
            GeometryReader { proxy in
                let width = max(1, proxy.size.width - 12)
                ScrollView(.vertical) {
                    tracks(clips)
                        .frame(width: width * viewport.scale)
                        .offset(x: -viewport.offset * width)
                        .frame(width: width, alignment: .leading)
                        .clipped()
                }
                .coordinateSpace(name: panelID)
                .background(TimelineWheel(viewport: $viewport))
                .padding(.horizontal, 6)
            }
            .frame(height: min(trackHeight, contentHeight))
            if contentHeight > 90 {
                Capsule().fill(.secondary.opacity(0.45)).frame(width: 44, height: 4)
                    .frame(maxWidth: .infinity, minHeight: 12)
                    .contentShape(Rectangle())
                    .focusable()
                    .focusEffectDisabled()
                    .accessibilityLabel("Timeline height")
                    .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                        trackHeight = min(contentHeight, max(88, min(contentHeight, trackHeight) + (key.key == .upArrow ? -20 : 20)))
                        return .handled
                    }
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { drag in
                        let initial = startHeight ?? min(trackHeight, contentHeight)
                        startHeight = initial
                        trackHeight = min(contentHeight, max(88, initial + drag.translation.height))
                    }.onEnded { _ in startHeight = nil })
            }

            if let key = editing, let clip = clips[key] {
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
        let groups = Dictionary(grouping: clips.keys) { key in
            key.split(separator: ".").count > 1 ? String(key.prefix { $0 != "." }) : ""
        }
        return VStack(alignment: .leading, spacing: 6) {
            DialTimelineScrubber(panelID: panelID, timeline: timeline, viewport: $viewport)
            ForEach(groups.keys.sorted(), id: \.self) { group in
                if !group.isEmpty {
                    Button {
                        if !collapsed.insert(group).inserted { collapsed.remove(group) }
                    } label: {
                        Label(group, systemImage: collapsed.contains(group) ? "chevron.right" : "chevron.down")
                    }
                }
                if !collapsed.contains(group) {
                    ForEach((groups[group] ?? []).sorted(), id: \.self) { key in
                        if let clip = clips[key] {
                            ClipBar(
                                panelID: panelID, name: key, duration: timeline.duration, clip: clip,
                                update: { update(key, $0) }, edit: {
                                    if !clip.props.isEmpty, !expandedTracks.insert(key).inserted {
                                        expandedTracks.remove(key)
                                        if editing == key { editing = nil }
                                    } else { editing = key }
                                })
                                .focused($focusedClip, equals: key)
                            ForEach(expandedTracks.contains(key) ? clip.props.keys.sorted() : [], id: \.self) { property in
                                if let track = clip.props[property] {
                                    ClipBar(
                                        panelID: panelID, name: "↳ " + property, duration: timeline.duration,
                                        clip: DialClip(at: clip.at + track.delay, transition: clip.transition, loop: clip.loop, steps: track.steps),
                                        update: { edited in
                                            var next = clip
                                            next.props[property]?.delay = max(0, edited.at - clip.at)
                                            next.props[property]?.steps = edited.steps
                                            update(key, next)
                                        }, edit: { editing = key })
                                }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            GeometryReader { proxy in
                Rectangle().fill(.primary.opacity(0.7)).frame(width: 1).padding(.top, 24)
                    .offset(x: proxy.size.width * min(1, timeline.time / timeline.duration))
            }.allowsHitTesting(false)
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
            let width = max(32, clip.length * pixels)
            let index = selectedStep ?? 0
            let segment = layout.segments.indices.contains(index) ? layout.segments[index] : 0..<1
            let center = (segment.lowerBound + segment.upperBound) / 2
            if clip.loop, clip.props.isEmpty {
                loopPreview(pixels: pixels)
            }
            HStack(spacing: 3) {
                Capsule().frame(width: 2, height: 14)
                Text((clip.physicsTimed ? "~ " : "") + name).lineLimit(1)
                Spacer(minLength: 0)
                Capsule().frame(width: 2, height: 14)
            }
            .padding(.horizontal, 7).frame(width: width, height: 36)
            .background(alignment: .leading) {
                if !clip.steps.isEmpty && (presenting || focused) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.primary.opacity(presenting ? 0.2 : 0.1))
                        .frame(width: width * (segment.upperBound - segment.lowerBound))
                        .offset(x: width * segment.lowerBound)
                }
            }
            .background(.primary.opacity(0.14), in: .rect(cornerRadius: 7))
            .overlay(alignment: .leading) {
                ForEach(clip.steps.indices.dropLast(), id: \.self) { i in
                    let boundary = layout.segments[i].upperBound * width
                    Rectangle().fill(.primary.opacity(0.75)).frame(width: 2, height: 26)
                        .frame(width: 18, height: 34).contentShape(Rectangle())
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
                    if !old.physicsTimed && x < 12 {
                        next.at = max(0, min(old.at + old.length - 0.01, old.at + delta))
                        next.resize(to: old.at + old.length - next.at)
                    } else if !old.physicsTimed && x > max(32, old.length * factor) - 12 {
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
        }.coordinateSpace(name: name).frame(height: 36)
    }

    private func loopPreview(pixels: CGFloat) -> some View {
        Canvas { context, size in
            let period = clip.length * pixels
            guard period > 0 else { return }
            var x = (clip.at + clip.length) * pixels
            // Merge subpixel repeats so drawing cost is bounded by the viewport.
            while x < size.width {
                let rect = CGRect(x: x + 1, y: 2, width: max(1, period - 2), height: size.height - 4)
                context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(.primary.opacity(0.07)))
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

    init(panelID: UUID, timeline: DialKitTimelineSnapshot, viewport: Binding<TimelineViewport> = .constant(.init())) {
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
            VStack(spacing: 0) {
                Canvas { context, size in
                    let count = max(1, Int(size.width / 64))
                    let step = timeline.duration / Double(count)
                    for i in 0...(count * 4) {
                        let x = size.width * CGFloat(i) / CGFloat(count * 4)
                        let major = i.isMultiple(of: 4)
                        let tick = CGRect(x: x, y: major ? 14 : 18, width: 1, height: major ? 8 : 4)
                        context.fill(Path(tick), with: .color(.secondary.opacity(major ? 0.6 : 0.3)))
                        if major {
                            let seconds = Double(i / 4) * step
                            let label = String(format: "%.*fs", step >= 0.1 ? 2 : 3, seconds)
                            context.draw(Text(label).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary),
                                         at: CGPoint(x: x, y: 6),
                                         anchor: i == 0 ? .leading : i == count * 4 ? .trailing : .center)
                        }
                    }
                }.frame(height: 22)
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.3)).frame(height: 4)
                    Capsule().fill(.primary).frame(width: width * min(1, timeline.time / timeline.duration), height: 4)
                    Circle().frame(width: 12).offset(x: (width - 12) * min(1, timeline.time / timeline.duration))
                }.frame(height: 18)
            }.frame(height: 40).contentShape(Rectangle())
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
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(panelID)).onChanged { drag in
                        let visibleWidth = width / viewport.scale
                        if initialZoom != nil || (resume == nil && NSEvent.modifierFlags.contains(.option)) {
                            let original = initialZoom ?? viewport
                            initialZoom = original
                            var next = original
                            next.zoom(to: original.scale * pow(2, Double(drag.translation.width) / 100),
                                      around: drag.startLocation.x / visibleWidth)
                            viewport = next
                            return
                        }
                        if NSEvent.modifierFlags.contains(.shift) { viewport = .init() }
                        if resume == nil {
                            resume = timeline.isPlaying
                            send(.pause)
                        }
                        let fraction = (viewport.offset + drag.location.x / visibleWidth) / viewport.scale
                        send(.seek(fraction * timeline.duration))
                    }.onEnded { _ in
                        if resume == true { send(.play) }
                        resume = nil
                        initialZoom = nil
                    })
        }.frame(height: 40)
    }

    private func seek(_ time: Double) {
        viewport.reveal(time / timeline.duration)
        send(.seek(time))
    }
}
