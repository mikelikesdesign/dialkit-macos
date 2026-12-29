import DialkitmacOS
import SwiftUI
import DialkitmacOSProtocol
#if canImport(AppKit)
import AppKit
#endif

@main
struct DialKitMacOSApp: App {
    #if canImport(AppKit)
    @NSApplicationDelegateAdaptor(DialKitAppDelegate.self) private var appDelegate
    #endif
    // A dedicated inspector can run beside the default one with its own bundle ID and port.
    private static var inspectorPort: UInt16 {
        if let port = Bundle.main.object(forInfoDictionaryKey: "DialKitInspectorPort") as? Int,
           let value = UInt16(exactly: port), value > 0 { return value }
        return DialKitConnectionDefaults.port
    }

    @StateObject private var service = DialKitInspectorService(port: DialKitMacOSApp.inspectorPort)
    @AppStorage("dialkit.inspector.darkMode") private var isDarkMode = true
    @AppStorage("dialkit.inspector.followSystem") private var followSystem = false

    private var appearance: Binding<InspectorAppearance> {
        Binding(get: { followSystem ? .system : isDarkMode ? .dark : .light }, set: { value in
            followSystem = value == .system
            if !followSystem { isDarkMode = value == .dark }
        })
    }

    var body: some Scene {
        WindowGroup(Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Dialkit macOS")) {
            InspectorView(appearance: appearance)
                .environmentObject(service)
                .frame(minWidth: 344, minHeight: 420)
                .background(DialTheme.panelBackground)
                .toolbarBackground(DialTheme.panelBackground, for: .windowToolbar)
                .toolbarBackground(.visible, for: .windowToolbar)
                .preferredColorScheme(followSystem ? nil : isDarkMode ? .dark : .light)
                .onAppear(perform: applyAppearance)
                .onChange(of: appearance.wrappedValue) { _, _ in applyAppearance() }
        }
        .defaultSize(width: 390, height: 720)
    }

    private func applyAppearance() {
        // Keep native title bars, text editors, and the color panel in sync too.
        NSApp.appearance = followSystem ? nil : NSAppearance(named: isDarkMode ? .darkAqua : .aqua)
    }
}

#if canImport(AppKit)
private final class DialKitAppDelegate: NSObject, NSApplicationDelegate {
    /// The Dialkit icon. A packaged app has it in Contents/Resources; `swift run` reads it
    /// from the SwiftPM resource bundle.
    private static let appIcon: NSImage? = {
        let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            ?? Bundle.module.url(forResource: "AppIcon", withExtension: "icns")
        return url.flatMap(NSImage.init(contentsOf:))
    }()

    /// Show the Dialkit icon in the Dock, never the generic "exec" icon of a bare executable.
    /// The Dock tile of an unbundled process is created when it becomes a regular app, so
    /// the icon is applied after that, and again once launching settles.
    private func applyAppIcon() {
        guard let icon = Self.appIcon else { return }
        NSApp.applicationIconImage = icon
        NSApp.dockTile.display()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        applyAppIcon()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Copies in Downloads and the build folder share a bundle identifier.
        // Reuse the oldest inspector instead of opening a second dead window.
        if let bundleID = Bundle.main.bundleIdentifier,
           let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter({ $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated })
            .min(by: { $0.processIdentifier < $1.processIdentifier }),
           existing.processIdentifier < ProcessInfo.processInfo.processIdentifier {
            existing.activate(options: [.activateAllWindows])
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.regular)
        applyAppIcon()
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.async { [weak self] in
            self?.applyAppIcon()
            NSApp.windows.first?.makeKeyAndOrderFront(nil)
        }
    }
}
#endif

enum InspectorAppearance: String, CaseIterable {
    case light = "Light", dark = "Dark", system = "System"
}

private struct AppearanceRow: View {
    @Binding var appearance: InspectorAppearance

    var body: some View {
        DialSegmentedRow(title: "Theme", options: InspectorAppearance.allCases.map {
            .init(value: $0, label: $0.rawValue)
        }, selection: appearance) { appearance = $0 }
    }
}

extension DialKitSessionSnapshot {
    var inspectorPanels: [DialKitPanelSnapshot] {
        panels.filter { $0.timeline == nil }
    }

    var timelinePanels: [DialKitPanelSnapshot] {
        panels.filter { ($0.timeline?.duration ?? 0) > 0 }
    }
}

struct InspectorView: View {
    @EnvironmentObject private var service: DialKitInspectorService
    @Binding var appearance: InspectorAppearance
    @State private var selectedPanelID: UUID?
    @State private var timelineVisible = true
    @State private var dockHeight: CGFloat = 400
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let panels = service.snapshot?.inspectorPanels ?? []
        let timelines = service.snapshot?.timelinePanels ?? []
        VStack(spacing: 0) {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    if let panel = panels.first(where: { $0.id == selectedPanelID }) ?? panels.first {
                        ScrollView(showsIndicators: false) {
                            StandalonePanelInspectorView(
                                panels: panels,
                                panel: panel,
                                selectedPanelID: $selectedPanelID,
                                appearance: $appearance,
                                timelineVisibility: timelines.isEmpty ? nil : $timelineVisible
                            )
                            .padding(8)
                        }
                    } else if !timelines.isEmpty {
                        timelineOnlyHeader
                    } else {
                        emptyState
                    }

                    if !timelines.isEmpty {
                        TimelineDock(panels: timelines, height: $dockHeight, availableHeight: geometry.size.height)
                            .frame(height: timelineVisible ? nil : 0, alignment: .top)
                            .clipped()
                            .allowsHitTesting(timelineVisible)
                            .accessibilityHidden(!timelineVisible)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: timelineVisible)
            }
            connectionFooter
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
        }
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .focusEffectDisabled()
        .onChange(of: panels.map(\.id)) { _, panelIDs in
            guard !panelIDs.isEmpty else {
                selectedPanelID = nil
                return
            }

            if let selectedPanelID, panelIDs.contains(selectedPanelID) {
                return
            }

            selectedPanelID = panelIDs.first
        }
    }

    private var timelineOnlyHeader: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Timeline").font(.system(size: 15, weight: .semibold))
                Spacer()
                TimelineToggle(isVisible: $timelineVisible)
            }
            .frame(height: DialMetrics.titleHeight)
            AppearanceRow(appearance: $appearance)
        }
        .padding(.horizontal, DialMetrics.panelInset)
        .padding(.bottom, DialMetrics.panelInset)
        .background(DialTheme.panelBackground, in: .rect(cornerRadius: DialMetrics.panelRadius))
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(DialTheme.textLabel)
                .frame(width: 56, height: 56)
                .background(DialRowBackground(cornerRadius: 16))

            Text(service.snapshot == nil ? "No App Connected" : "No Panels Available")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(DialTheme.textRoot)

            Text(service.snapshot == nil
                 ? "Run an app or Preview that starts DialKitAgent."
                 : "Open a view that contains a DialPanelState.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DialTheme.textMuted)
                .multilineTextAlignment(.center)

            Button {
                service.requestSnapshot()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Refresh")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(DialTheme.textLabel)
                .frame(height: 36)
                .padding(.horizontal, 12)
                .background(DialRowBackground(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            AppearanceRow(appearance: $appearance)
                .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var connectionFooter: some View {
        VStack(spacing: 4) {
            Text(service.status)
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(DialTheme.textMuted)
                .lineLimit(2)
                .multilineTextAlignment(.center)

            if let lastLog = service.lastLog {
                Text(lastLog)
                    .font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(DialTheme.textMuted.opacity(0.8))
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
            }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }
}

private struct StandalonePanelInspectorView: View {
    @StateObject private var highlight = ShortcutHighlight()
    let panels: [DialKitPanelSnapshot]
    let panel: DialKitPanelSnapshot
    @Binding var selectedPanelID: UUID?
    @Binding var appearance: InspectorAppearance
    let timelineVisibility: Binding<Bool>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                panelHeader
                if let timelineVisibility {
                    TimelineToggle(isVisible: timelineVisibility)
                }
                if let speed = panel.playbackSpeed {
                    DialPanelTools(panelID: panel.id, speed: speed)
                }
            }
            .foregroundStyle(DialTheme.icon)
            .frame(height: DialMetrics.titleHeight)
            .padding(.horizontal, 2)

            PanelControlsView(panel: panel)
                .environmentObject(highlight)
                .id(panel.id)

            AppearanceRow(appearance: $appearance)
                .padding(.top, DialMetrics.folderGap)
        }
        .padding(.horizontal, DialMetrics.panelInset)
        .padding(.bottom, DialMetrics.panelInset)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            if panel.shortcuts != nil || panel.shortcutOptions != nil { DialShortcuts(panel: panel, highlight: highlight) }
            DialTheme.panelBackground
        }
        .clipShape(.rect(cornerRadius: DialMetrics.panelRadius))
    }

    @ViewBuilder
    private var panelHeader: some View {
        if panels.count > 1 {
            Menu {
                ForEach(panels) { candidate in
                    Button(candidate.name) {
                        selectedPanelID = candidate.id
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(panel.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DialTheme.textRoot)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DialTheme.icon)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 12) {
                Text(panel.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DialTheme.textRoot)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .frame(height: 24)
        }
    }
}

private struct PanelControlsView: View {
    let panel: DialKitPanelSnapshot

    @State private var expandedGroups: [String: Bool] = [:]

    var body: some View {
        let accordionIDs = accordionIDs(in: panel.controls)

        VStack(alignment: .leading, spacing: 0) {
            VersionGalleryView(panel: panel)
                .padding(.bottom, DialMetrics.rowGap)

            DialControlList(panelID: panel.id, controls: panel.controls, expansionBinding: expansionBinding)
        }
        .onAppear {
            expandedGroups = expandedGroups.filter { accordionIDs.contains($0.key) }
        }
        .onChange(of: accordionIDs) { _, newValue in
            expandedGroups = expandedGroups.filter { newValue.contains($0.key) }
        }
    }

    private func expansionBinding(id: String, defaultOpen: Bool) -> Binding<Bool> {
        Binding {
            expandedGroups[id] ?? defaultOpen
        } set: { newValue in
            expandedGroups[id] = newValue
        }
    }

    private func accordionIDs(in controls: [DialKitControlSnapshot]) -> Set<String> {
        controls.reduce(into: Set<String>()) { ids, control in
            switch control.kind {
            case .spring, .transition:
                ids.insert(control.id)
            case let .group(_, children):
                ids.insert(control.id)
                ids.formUnion(accordionIDs(in: children))
            default:
                break
            }
        }
    }
}

/// A section breaks the run of connected controls on either side of it.
struct DialControlList: View {
    let panelID: UUID
    let controls: [DialKitControlSnapshot]
    let expansionBinding: (String, Bool) -> Binding<Bool>

    static func isRow(_ control: DialKitControlSnapshot) -> Bool {
        switch control.kind {
        case .spring, .transition, .group: return false
        default: return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(controls.enumerated()), id: \.element.id) { index, control in
                let previousRow = index > 0 && Self.isRow(controls[index - 1])
                let nextRow = index + 1 < controls.count && Self.isRow(controls[index + 1])
                let view = ControlInspectorView(panelID: panelID, control: control, expansionBinding: expansionBinding)
                if Self.isRow(control) {
                    let top = previousRow ? 0 : DialMetrics.rowRadius
                    let bottom = nextRow ? 0 : DialMetrics.rowRadius
                    view.environment(\.joinedDialRows, true)
                        .overlay(alignment: .top) {
                            if previousRow { Rectangle().fill(DialTheme.rowLine).frame(height: 1).allowsHitTesting(false) }
                        }
                        .clipShape(.rect(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                         bottomTrailingRadius: bottom, topTrailingRadius: top))
                        .padding(.top, previousRow || index == 0 ? 0 : DialMetrics.folderGap)
                } else {
                    view.padding(.top, index == 0 ? 0 : DialMetrics.folderGap)
                }
            }
        }
    }
}

private struct ControlInspectorView: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panelID: UUID
    let control: DialKitControlSnapshot
    let expansionBinding: (String, Bool) -> Binding<Bool>

    var body: some View {
        row.modifier(DialControlTools(panelID: panelID, control: control))
    }

    private func binding<T>(_ value: T, _ encode: @escaping (T) -> DialKitControlValue) -> Binding<T> {
        Binding(get: { value }, set: { next in
            service.setControlValue(panelID: panelID, path: control.path, value: encode(next))
        })
    }

    @ViewBuilder private var row: some View {
        switch control.kind {
        case let .range(axis, values):
            DialRangeRow(title: control.label, axis: axis, values: binding(values, DialKitControlValue.numbers))
        case let .angle(step, value):
            DialAngleRow(title: control.label, step: step, degrees: binding(value, DialKitControlValue.number))
        case let .vector(axes, link, values):
            DialVectorRow(title: control.label, axes: axes, initialLink: link, values: binding(values, DialKitControlValue.numbers))
        case let .anchor(value):
            DialAnchorRow(title: control.label, value: binding(value, DialKitControlValue.string))
        case let .integer(axis, seed, value):
            DialIntegerRow(title: control.label, axis: axis, seed: seed, value: binding(value, DialKitControlValue.integerEdit))
        case let .progress(duration, loop, value):
            DialProgressRow(title: control.label, source: .init(panelID: panelID, path: control.path),
                            duration: duration, loop: loop, value: binding(value, DialKitControlValue.number))
                .id(service.snapshot?.panels.first(where: { $0.id == panelID })?.activePresetID)
        case let .pad(x, y, initial, value):
            DialPadRow(title: control.label, x: x, y: y, initial: initial, value: binding(value) { .numbers([$0.x, $0.y]) })
        case let .path(size, value):
            DialPathRow(panelID: panelID, path: control.path, title: control.label, size: size, value: binding(value, DialKitControlValue.string))
        case let .image(options, value):
            DialImageRow(panelID: panelID, path: control.path, imageID: control.imageID,
                         title: control.label, options: options.map { DialOption($0.value, label: $0.label) },
                         value: Binding(get: { value }, set: { service.setImage(panelID: panelID, path: control.path, value: $0) }))
            .id(service.snapshot?.panels.first(where: { $0.id == panelID })?.activePresetID)
        case let .monitor(range, interval, decimals, unit):
            DialMonitorRow(title: control.label, panelID: panelID, path: control.path, range: range,
                           interval: interval, decimals: decimals, unit: unit)
        case let .slider(value, lowerBound, upperBound, step, unit):
            DialSliderRow(
                title: control.label,
                value: value,
                range: lowerBound...upperBound,
                step: step,
                unit: unit,
                numericType: control.numericType ?? .double,
                source: DialSliderValueSource(panelID: panelID, path: control.path)
            ) {
                service.setControlValue(panelID: panelID, path: control.path, value: .number($0))
            }
        case let .toggle(value):
            DialToggleRow(title: control.label, isOn: value) {
                service.setControlValue(panelID: panelID, path: control.path, value: .bool($0))
            }
        case let .text(value, placeholder):
            DialTextRow(title: control.label, value: value, placeholder: placeholder ?? "") {
                service.setControlValue(panelID: panelID, path: control.path, value: .string($0))
            }
            .id(service.snapshot?.panels.first(where: { $0.id == panelID })?.activePresetID)
        case let .color(value):
            DialColorRow(title: control.label, hexValue: value, allowGradient: control.allowGradient) {
                service.setControlValue(panelID: panelID, path: control.path, value: .string($0))
            }
        case let .select(value, options):
            DialSelectRow(title: control.label, options: options, selection: value) {
                service.setControlValue(panelID: panelID, path: control.path, value: .string($0))
            }
        case let .spring(value):
            DialSpringControl(
                title: control.label,
                value: value,
                source: DialSliderValueSource(panelID: panelID, path: control.path),
                isExpanded: expansionBinding(control.id, true),
                onComponentChange: {
                    service.setMotionComponent(panelID: panelID, path: control.path, component: $0)
                }
            ) {
                service.setControlValue(panelID: panelID, path: control.path, value: .spring($0))
            }
        case let .transition(value):
            DialTransitionControl(
                title: control.label,
                value: value,
                source: DialSliderValueSource(panelID: panelID, path: control.path),
                isExpanded: expansionBinding(control.id, true),
                onComponentChange: {
                    service.setMotionComponent(panelID: panelID, path: control.path, component: $0)
                }
            ) {
                service.setControlValue(panelID: panelID, path: control.path, value: .transition($0))
            }
        case let .group(collapsed, controls):
            DialFolderSection(title: control.label, isExpanded: expansionBinding(control.id, !collapsed)) {
                DialControlList(panelID: panelID, controls: controls, expansionBinding: expansionBinding)
            }
        case .action:
            DialActionButton(title: control.label) {
                service.triggerAction(panelID: panelID, path: control.path)
            }
        }
    }
}

/// Matches the web add-version outline.
private struct DialAddVersionIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (start, end) in [
            (CGPoint(x: 4, y: 6), CGPoint(x: 20, y: 6)),
            (CGPoint(x: 4, y: 12), CGPoint(x: 10, y: 12)),
            (CGPoint(x: 4, y: 18), CGPoint(x: 10, y: 18)),
            (CGPoint(x: 15, y: 15), CGPoint(x: 21, y: 15)),
            (CGPoint(x: 18, y: 12), CGPoint(x: 18, y: 18))
        ] {
            path.move(to: CGPoint(x: rect.minX + start.x / 24 * rect.width, y: rect.minY + start.y / 24 * rect.height))
            path.addLine(to: CGPoint(x: rect.minX + end.x / 24 * rect.width, y: rect.minY + end.y / 24 * rect.height))
        }
        return path
    }
}

private let dialFolderIconAnimation = Animation.spring(duration: 0.35, bounce: 0.15)
private let dialFolderContentAnimation = Animation.spring(duration: 0.35, bounce: 0.1)

private struct DialFolderSection<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    var motion = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(dialFolderContentAnimation) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DialTheme.textSection)

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DialTheme.icon)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .animation(dialFolderIconAnimation, value: isExpanded)
                }
                .frame(height: DialMetrics.rowHeight)
                .padding(.horizontal, 2)
            }
            .buttonStyle(.plain)

            if isExpanded {
                if motion {
                    VStack(spacing: 0, content: content).joinedDialRows()
                } else {
                    content()
                }
            }
        }
    }
}

private struct DialSegmentOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String

    var id: String { label }
}

private let dialSegmentedControlAnimation = Animation.timingCurve(0.25, 1, 0.5, 1, duration: 0.2)

private struct DialSegmentedControl<Value: Hashable>: View {
    let options: [DialSegmentOption<Value>]
    let selection: Value
    let onSelect: (Value) -> Void

    private var controlWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let widestLabel = options.map {
            ($0.label as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        let segmentCount = CGFloat(max(options.count, 2))
        let defaultWidth = segmentCount * 56
        let paddedLabelWidth = (ceil(widestLabel) + (options.count > 2 ? 16 : 24)) * segmentCount + 4
        return max(defaultWidth, paddedLabelWidth)
    }

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = 2
            let segmentWidth = max((proxy.size.width - inset * 2) / CGFloat(max(options.count, 1)), 0)
            let segmentHeight = max(proxy.size.height - inset * 2, 0)
            let selectedIndex = CGFloat(options.firstIndex(where: { $0.value == selection }) ?? 0)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.clear)

                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(DialTheme.surfaceActive)
                    .frame(width: segmentWidth, height: segmentHeight)
                    .offset(x: selectedIndex * segmentWidth + inset)
                    .animation(dialSegmentedControlAnimation, value: selection)

                HStack(spacing: 0) {
                    ForEach(options) { option in
                        Text(option.label)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selection == option.value ? DialTheme.textPrimary : DialTheme.textLabel)
                            .frame(width: segmentWidth, height: segmentHeight)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard selection != option.value else {
                                    return
                                }

                                withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                                    onSelect(option.value)
                                }
                            }
                            .accessibilityAddTraits(selection == option.value ? .isSelected : [])
                            .accessibilityLabel(option.label)
                            .accessibilityAction {
                                onSelect(option.value)
                            }
                    }
                }
                .padding(inset)
            }
        }
        .frame(width: controlWidth, height: DialMetrics.fieldHeight + 4)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            guard let i = options.firstIndex(where: { $0.value == selection }) else { return .ignored }
            let index: Int
            switch press.key {
            case .home: index = 0
            case .end: index = options.count - 1
            case .leftArrow, .upArrow: index = max(0, i - 1)
            default: index = min(options.count - 1, i + 1)
            }
            if index != i { onSelect(options[index].value) }
            return .handled
        }
    }
}

private struct DialSegmentedRow<Value: Hashable>: View {
    let title: String
    let options: [DialSegmentOption<Value>]
    let selection: Value
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 12) {
            DialShortcutLabel(title: title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DialTheme.textLabel)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)

            DialSegmentedControl(options: options, selection: selection, onSelect: onSelect)
        }
        .frame(height: DialMetrics.rowHeight)
        .padding(.leading, DialMetrics.rowInset)
        .padding(.trailing, DialMetrics.fieldInset - 2)
        .background(DialRowBackground())
    }
}

private struct DialToggleRow: View {
    let title: String
    let isOn: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        DialSegmentedRow(
            title: title,
            options: [
                .init(value: false, label: "Off"),
                .init(value: true, label: "On")
            ],
            selection: isOn,
            onSelect: onChange
        )
    }
}

private struct DialSelectRow: View {
    let title: String
    let options: [DialKitOptionSnapshot]
    let selection: String
    let onChange: (String) -> Void

    private var selectedLabel: String {
        options.first(where: { $0.value == selection })?.label ?? selection
    }

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button(option.label) {
                    onChange(option.value)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DialTheme.textLabel)

                Spacer(minLength: 10)

                Text(selectedLabel)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DialTheme.textLabel)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DialTheme.icon)
            }
            .frame(height: DialMetrics.rowHeight)
            .padding(.horizontal, DialMetrics.rowInset)
            .background(DialRowBackground())
        }
        .buttonStyle(.plain)
    }
}

private struct DialTextRow: View {
    let title: String
    let value: String
    let placeholder: String
    let onChange: (String) -> Void

    // Edit a local draft so each keystroke does not wait for the app's snapshot
    // round-trip before appearing. Changes are sent while typing, but the field
    // only re-syncs from the remote value when it is not focused.
    @State private var draft: String
    @State private var isFocused = false

    init(title: String, value: String, placeholder: String, onChange: @escaping (String) -> Void) {
        self.title = title
        self.value = value
        self.placeholder = placeholder
        self.onChange = onChange
        self._draft = State(initialValue: value)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DialTheme.textInputIdle)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 18, alignment: .top)

            GrowingTextInput(text: $draft, placeholder: placeholder, label: title,
                             color: NSColor(isFocused ? DialTheme.ink : DialTheme.textInputIdle),
                             placeholderColor: NSColor(DialTheme.textInputPlaceholder)) { focused in
                isFocused = focused
            }
                .overlay(alignment: .bottom) {
                    if isFocused {
                        Rectangle().fill(DialTheme.textInputFocusRing).frame(height: 1).padding(.leading, 4)
                    }
                }
                .onChange(of: draft) { _, newValue in
                    guard isFocused, newValue != value else { return }
                    onChange(newValue)
                }
                .onChange(of: value) { _, newValue in
                    guard !isFocused else { return }
                    draft = newValue
                }
                .onChange(of: isFocused) { _, focused in
                    if focused {
                        draft = value
                    } else if draft != value {
                        onChange(draft)
                    }
                }
        }
        .padding(.vertical, 9)
        .frame(minHeight: 36)
        .padding(.horizontal, DialMetrics.rowInset)
        .background(DialRowBackground())
    }
}

private struct DialColorRow: View {
    let title: String
    let hexValue: String
    let onChange: (String) -> Void

    @State private var draft: String
    @FocusState private var isFocused: Bool

    @State private var editingFill = false
    @State private var colorOwner = UUID()
    let allowGradient: Bool?

    init(title: String, hexValue: String, allowGradient: Bool?, onChange: @escaping (String) -> Void) {
        self.title = title
        self.allowGradient = allowGradient
        self.hexValue = hexValue
        self.onChange = onChange
        self._draft = State(initialValue: hexValue.uppercased())
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DialTheme.textLabel)

            Spacer(minLength: 8)

            if hexValue.hasPrefix("#") {
                TextField("#FFFFFF", text: $draft)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .font(DialMetrics.readout)
                    .foregroundStyle(DialTheme.textLabel)
                    .frame(width: 96)
                    .focused($isFocused)
                    .onSubmit(commitDraft)
                    .onChange(of: isFocused) { _, focused in
                        if !focused { commitDraft() }
                    }
                    .onChange(of: hexValue, initial: true) { _, newValue in
                        guard !isFocused else { return }
                        draft = newValue.uppercased()
                    }

                if allowGradient == nil {
                    DialColorSwatchPicker(hexValue: hexValue) { hex in
                        draft = hex.uppercased()
                        onChange(hex)
                    }
                }
            } else if allowGradient == nil {
                Text(DialFill(hexValue)?.mode.rawValue.capitalized ?? "Fill").foregroundStyle(DialTheme.textMuted)
            }
            if let allowGradient {
                Button { editingFill = true } label: {
                    DialFillPreview(css: hexValue)
                        .background(DialCheckerboard())
                        .frame(width: hexValue.hasPrefix("#") ? 20 : 84, height: hexValue.hasPrefix("#") ? 20 : 18).clipShape(.rect(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(DialTheme.border))
                }
                .buttonStyle(.plain)
                .help("Edit color and gradient")
                .contextMenu {
                    if hexValue.hasPrefix("#") {
                        Button("Open macOS color panel") {
                            DialNativeColorPanel.shared.open(owner: colorOwner, hexValue: hexValue, onChange: onChange)
                        }
                    }
                }
                .onDisappear { DialNativeColorPanel.shared.endEditing(owner: colorOwner) }
                .accessibilityLabel("Edit " + title)
                .popover(isPresented: $editingFill) {
                    DialFillEditor(title: title, value: Binding(get: { hexValue }, set: onChange), allowGradient: allowGradient)
                        .environment(\.joinedDialRows, false)
                }
            }
        }
        .frame(height: DialMetrics.rowHeight)
        .padding(.leading, DialMetrics.rowInset)
        .padding(.trailing, hexValue.hasPrefix("#") ? 8 : 9)
        .background(editingFill ? DialTheme.surfaceActive : DialTheme.surface)
    }

    private func commitDraft() {
        let next = InspectorDraft.color(draft, fallback: hexValue)
        draft = next
        if next != hexValue.uppercased() { onChange(next) }
    }

}

private struct DialColorSwatchPicker: View {
    let hexValue: String
    let onChange: (String) -> Void
    @State private var colorOwner = UUID()

    private var displayColor: Color {
        color(from: hexValue)
    }

    var body: some View {
        Button {
            #if canImport(AppKit)
            DialNativeColorPanel.shared.open(owner: colorOwner, hexValue: hexValue, onChange: onChange)
            #endif
        } label: {
            RoundedRectangle(cornerRadius: 5)
                .fill(displayColor)
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(DialTheme.borderHover, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .frame(width: 20, height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityLabel("Choose color")
        .help("Open the macOS color panel")
        .onDisappear {
            #if canImport(AppKit)
            DialNativeColorPanel.shared.endEditing(owner: colorOwner)
            #endif
        }
    }
}

#if canImport(AppKit)
final class DialNativeColorPanel: NSObject {
    static let shared = DialNativeColorPanel()

    private let panel: NSColorPanel
    private var owner: UUID?
    private var onChange: ((String) -> Void)?
    private var observers: [NSObjectProtocol] = []

    init(panel: NSColorPanel = .shared) {
        self.panel = panel
        super.init()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func open(owner: UUID, hexValue: String, onChange: @escaping (String) -> Void) {
        beginEditing(owner: owner, hexValue: hexValue, onChange: onChange)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func beginEditing(owner: UUID, hexValue: String, onChange: @escaping (String) -> Void) {
        // Remove the previous observer before setting the new row's color;
        // programmatic color changes can also post a color notification.
        clearSession()
        panel.showsAlpha = true
        panel.isContinuous = true
        panel.color = nsColor(from: hexValue)
        self.owner = owner
        self.onChange = onChange
        observers.append(NotificationCenter.default.addObserver(
            forName: NSColorPanel.colorDidChangeNotification, object: panel, queue: .main
        ) { [weak self] notification in
            guard let self, self.owner == owner,
                  let panel = notification.object as? NSColorPanel,
                  let hex = hexString(from: panel.color) else { return }
            self.onChange?(hex)
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: .main
        ) { [weak self] _ in
            self?.endEditing(owner: owner)
        })
    }

    func endEditing(owner: UUID) {
        // A disappearing old row must not close a picker opened by a new row.
        guard self.owner == owner else { return }
        clearSession()
        panel.orderOut(nil)
    }

    private func clearSession() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        onChange = nil
        owner = nil
    }
}
#endif

struct DialSliderRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String?
    var numericType: DialKitSliderValueType = .double
    let source: DialSliderValueSource
    let onChange: (Double) -> Void

    @State private var labelWidth: CGFloat = 0
    @State private var readoutWidth: CGFloat = 0
    @State private var interaction = DialSliderEditingState()
    @State private var draftValue = ""
    @State private var isValueEditing = false
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    private var displayedValue: Double { interaction.displayedValue(remote: value) }
    @Environment(\.joinedDialRows) private var joined
    private var isSliderActive: Bool { isHovered || interaction.isDragging }

    private var progress: CGFloat {
        guard range.upperBound > range.lowerBound else { return 0 }
        return CGFloat((displayedValue - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)

            ZStack(alignment: .leading) {
                DialRowBackground()

                ForEach(DialSliderTicks.positions(range: range, step: step), id: \.self) { position in
                    Capsule()
                        .fill(DialTheme.ink.opacity(isSliderActive ? 0.15 : 0))
                        .frame(width: 1, height: 8)
                        .offset(x: width * CGFloat(position) - 0.5)
                        .animation(.easeOut(duration: 0.2), value: isSliderActive)
                        .allowsHitTesting(false)
                }

                Rectangle()
                    .fill(isSliderActive ? DialTheme.borderHover : DialTheme.surfaceActive)
                    .animation(.easeOut(duration: 0.15), value: isSliderActive)
                    .frame(width: width * max(0, min(progress, 1)))

                sliderHandle(width: width)

                Color.clear
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .allowsHitTesting(!isValueEditing)
                    .gesture(sliderDragGesture(width: width))

                HStack(spacing: 12) {
                    DialShortcutLabel(title: title)
                        .background(widthReader($labelWidth))
                        .allowsHitTesting(false)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DialTheme.textLabel)

                    Spacer(minLength: 0)

                    valueEditor.background(widthReader($readoutWidth))
                }
                .padding(.horizontal, DialMetrics.rowInset)
            }
            .clipShape(.rect(cornerRadius: joined ? 0 : DialMetrics.rowRadius))
            .scaleEffect(x: reduceMotion ? 1 : 1 + abs(interaction.stretch) / width, y: 1)
            .offset(x: reduceMotion ? 0 : interaction.stretch / 2)
            .animation(reduceMotion || interaction.isDragging ? nil : .spring(duration: 0.25), value: interaction.stretch)
        }
        .frame(height: DialMetrics.rowHeight)
        .onHover { isHovered = $0 }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .home, .end, .pageUp, .pageDown]) { press in
            guard !isValueEditing else { return .ignored }
            if press.key == .return {
                draftValue = formatted(displayedValue, step: step, unit: nil)
                isValueEditing = true
            } else {
                if press.key == .home || press.key == .end {
                    onChange(snappedValue(press.key == .home ? range.lowerBound : range.upperBound))
                    return .handled
                }
                let direction = [.leftArrow, .downArrow, .pageDown].contains(press.key) ? -1.0 : 1.0
                let large = press.modifiers.contains(.shift) || press.key == .pageUp || press.key == .pageDown
                let increment = step > 0 ? step : (range.upperBound - range.lowerBound) / 100
                onChange(snappedValue(displayedValue + direction * increment * (large ? 10 : 1)))
            }
            return .handled
        }
        .modifier(MotionFieldTools(source: source, title: title))
        .modifier(DialSliderSnapshotObserver(source: source) { newValue, acknowledged in
            interaction.receive(newValue, acknowledgingEdit: acknowledged)
        })
        .onAppear {
            interaction.configure(numericType: numericType)
            draftValue = formatted(displayedValue, step: step, unit: nil)
        }
        .onChange(of: value) { _, _ in
            interaction.receive(value)
            guard !isValueEditing else {
                return
            }

            draftValue = formatted(displayedValue, step: step, unit: nil)
        }
        .onChange(of: range) { _, _ in resetForConfigurationChange() }
        .onChange(of: step) { _, _ in resetForConfigurationChange() }
        .onChange(of: numericType) { _, newValue in
            interaction.configure(numericType: newValue)
            resetForConfigurationChange()
        }
    }

    @ViewBuilder
    private var valueEditor: some View {
        if isValueEditing {
            HStack(spacing: 2) {
                DialInlineNumberTextField(
                    text: $draftValue,
                    onCommit: {
                        commitDraftValue()
                        isValueEditing = false
                    },
                    onBlur: {
                        commitDraftValue()
                        isValueEditing = false
                    },
                    onCancel: {
                        draftValue = formatted(displayedValue, step: step, unit: nil)
                        isValueEditing = false
                    }
                )
                    .frame(width: valueEditorWidth)
                    .background {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(DialTheme.ink.opacity(0.10))
                            .padding(.horizontal, -4)
                            .padding(.vertical, -2)
                    }

                if let unit {
                    Text(unit)
                        .font(DialMetrics.readout)
                        .foregroundStyle(DialTheme.ink)
                }
            }
        } else {
            Text(formatted(displayedValue, step: step, unit: unit))
                .font(DialMetrics.readout)
                .foregroundStyle(isFocused || isSliderActive ? DialTheme.ink : DialTheme.textLabel)
                .frame(minWidth: valueEditorWidth, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture {
                    draftValue = formatted(displayedValue, step: step, unit: nil)
                    isValueEditing = true
                }
        }
    }

    private var valueEditorWidth: CGFloat {
        let longestCount = [
            formatted(range.lowerBound, step: step, unit: nil).count,
            formatted(range.upperBound, step: step, unit: nil).count,
            formatted(displayedValue, step: step, unit: nil).count,
            draftValue.count
        ].max() ?? 4

        return max(CGFloat(longestCount) * 9 + 18, 54)
    }

    private func widthReader(_ width: Binding<CGFloat>) -> some View {
        GeometryReader { proxy in
            Color.clear.onChange(of: proxy.size.width, initial: true) { _, value in width.wrappedValue = value }
        }
    }

    private func sliderHandle(width: CGFloat) -> some View {
        let x = max(7, min(width - 7, width * progress))
        let overlapsText = x < labelWidth + 15 || x > width - readoutWidth - 15
        let opacity = overlapsText ? 0.1 : interaction.isDragging ? 0.9 : 0.5
        return Capsule()
            .fill(DialTheme.textPrimary)
            .frame(width: 3, height: 20)
            .scaleEffect(x: isSliderActive ? 1 : 0.25, y: overlapsText ? 0.75 : 1)
            .opacity(isSliderActive ? opacity : 0)
            .animation(reduceMotion ? nil : .spring(duration: 0.22), value: isSliderActive)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: opacity)
            .offset(x: x - 1.5)
            .allowsHitTesting(false)
    }

    private func sliderDragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                interaction.begin(remote: value)
                if let next = interaction.updatePointer(translation: gesture.translation, width: Double(width), range: range, step: step) {
                    onChange(next)
                }
            }
            .onEnded { gesture in
                // Match the original DialKit click spring; scrubbing stays immediate.
                let animation: Animation? = interaction.isClick(translation: gesture.translation) && !reduceMotion
                    ? .interpolatingSpring(mass: 0.8, stiffness: 300, damping: 25, initialVelocity: 0)
                    : nil
                let next = withAnimation(animation) {
                    interaction.endPointer(at: Double(gesture.location.x), translation: gesture.translation, width: Double(width), remote: value, range: range, step: step)
                }
                if let next {
                    onChange(next)
                }
            }
    }

    private func commitDraftValue() {
        let normalized = draftValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: unit ?? "", with: "")

        guard let rawValue = DialNumber.parse(normalized) else {
            draftValue = formatted(displayedValue, step: step, unit: nil)
            return
        }

        let nextValue = snappedValue(rawValue)
        draftValue = formatted(nextValue, step: step, unit: nil)
        if interaction.commit(nextValue, remote: value, step: step) {
            onChange(nextValue)
        }
    }

    private func snappedValue(_ rawValue: Double) -> Double {
        DialNumber.round(rawValue, step: step, within: range)
    }

    private func resetForConfigurationChange() {
        interaction.resetForConfigurationChange()
        draftValue = formatted(value, step: step, unit: nil)
        isValueEditing = false
    }

}

#if canImport(AppKit)
struct DialInlineNumberTextField: NSViewRepresentable {
    @Binding var text: String
    let onCommit: () -> Void
    let onBlur: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let textField = NSTextField()
        textField.delegate = context.coordinator
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.alignment = .right
        textField.usesSingleLineMode = true
        textField.lineBreakMode = .byClipping
        textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        textField.textColor = .labelColor
        textField.stringValue = text
        textField.cell?.isScrollable = true
        context.coordinator.installClickAwayMonitor(for: textField)
        return textField
    }

    func updateNSView(_ textField: NSTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.installClickAwayMonitor(for: textField)

        if textField.stringValue != text {
            textField.stringValue = text
        }

        guard !context.coordinator.didRequestFocus else { return }
        context.coordinator.didRequestFocus = true
        DispatchQueue.main.async {
            guard !context.coordinator.isFinishing, let window = textField.window,
                  window.firstResponder !== textField.currentEditor() else {
                return
            }

            window.makeFirstResponder(textField)
            textField.currentEditor()?.selectAll(nil)
        }
    }

    static func dismantleNSView(_ nsView: NSTextField, coordinator: Coordinator) {
        coordinator.removeClickAwayMonitor()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private enum FinishAction { case commit, blur, cancel }
        var parent: DialInlineNumberTextField
        private var clickAwayMonitor: Any?
        fileprivate var isFinishing = false
        fileprivate var didRequestFocus = false

        init(parent: DialInlineNumberTextField) {
            self.parent = parent
        }

        func installClickAwayMonitor(for textField: NSTextField) {
            guard clickAwayMonitor == nil else {
                return
            }

            clickAwayMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self, weak textField] event in
                guard let self, let textField else {
                    return event
                }

                guard event.window === textField.window else {
                    self.finishEditing(text: textField.stringValue, action: .blur)
                    return event
                }

                let point = textField.convert(event.locationInWindow, from: nil)
                guard !textField.bounds.insetBy(dx: -6, dy: -6).contains(point) else {
                    return event
                }

                self.finishEditing(text: textField.stringValue, action: .blur)
                textField.window?.makeFirstResponder(nil)
                return event
            }
        }

        func removeClickAwayMonitor() {
            if let clickAwayMonitor {
                NSEvent.removeMonitor(clickAwayMonitor)
                self.clickAwayMonitor = nil
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let textField = notification.object as? NSTextField else {
                return
            }

            parent.text = textField.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let textField = notification.object as? NSTextField else {
                return
            }

            finishEditing(text: textField.stringValue, action: .blur)
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                finishEditing(text: textView.string, action: .commit)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                finishEditing(text: textView.string, action: .cancel)
                return true
            default:
                return false
            }
        }

        private func finishEditing(text: String, action: FinishAction) {
            guard !isFinishing else {
                return
            }

            isFinishing = true
            switch action {
            case .commit:
                parent.text = text
                parent.onCommit()
            case .blur:
                parent.text = text
                parent.onBlur()
            case .cancel:
                parent.onCancel()
            }

            removeClickAwayMonitor()
        }
    }
}
#endif

private struct DialActionButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DialShortcutLabel(title: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DialTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: DialMetrics.rowHeight)
                .padding(.horizontal, DialMetrics.rowInset)
                .background(DialRowBackground())
        }
        .buttonStyle(.plain)
    }
}

private struct DialSpringControl: View {
    let title: String
    let value: DialKitSpringValue
    let source: DialSliderValueSource
    @Binding var isExpanded: Bool
    let onComponentChange: (DialKitMotionComponent) -> Void
    let onChange: (DialKitSpringValue) -> Void
    @State private var previous: [SpringMode: DialKitSpringValue] = [:]

    var body: some View {
        DialFolderSection(
            title: title,
            isExpanded: $isExpanded,
            motion: true
        ) {
            SpringVisualization(spring: value)
                .frame(height: 140)

            DialSegmentedRow(
                title: "Type",
                options: SpringMode.allCases.map { .init(value: $0, label: $0.label) },
                selection: value.mode
            ) { mode in
                previous[value.mode] = value
                onChange(previous[mode] ?? value.switching(to: mode))
            }.dialRowSeparator()

            switch value {
            case let .time(duration, bounce):
                DialSliderRow(title: "Duration", value: duration, range: 0.1...1, step: 0.05, unit: "s", source: source.component(.duration)) {
                    onComponentChange(.duration($0))
                }
                DialSliderRow(title: "Bounce", value: bounce, range: 0...1, step: 0.05, unit: nil, source: source.component(.bounce)) {
                    onComponentChange(.bounce($0))
                }
            case let .physics(stiffness, damping, mass):
                DialSliderRow(title: "Stiffness", value: stiffness, range: InspectorMotionParameters.stiffnessRange, step: InspectorMotionParameters.stiffnessStep, unit: nil, source: source.component(.stiffness)) {
                    onComponentChange(.stiffness($0))
                }
                DialSliderRow(title: "Damping", value: damping, range: 1...100, step: 1, unit: nil, source: source.component(.damping)) {
                    onComponentChange(.damping($0))
                }
                DialSliderRow(title: "Mass", value: mass, range: 0.1...10, step: 0.1, unit: nil, source: source.component(.mass)) {
                    onComponentChange(.mass($0))
                }
            }
        }
    }
}

struct DialTransitionControl: View {
    let title: String
    let value: DialKitTransitionValue
    let source: DialSliderValueSource
    @Binding var isExpanded: Bool
    let onComponentChange: (DialKitMotionComponent) -> Void
    let onChange: (DialKitTransitionValue) -> Void
    @State private var previous: [TransitionMode: DialKitTransitionValue] = [:]

    var body: some View {
        DialFolderSection(
            title: title,
            isExpanded: $isExpanded,
            motion: true
        ) {
            switch value {
            case let .easing(_, bezier):
                EasingVisualization(bezier: bezier) { onComponentChange(.bezier($0)) }
                    .frame(height: 140)
            case let .spring(spring):
                SpringVisualization(spring: spring)
                    .frame(height: 140)
            }

            DialSegmentedRow(
                title: "Type",
                options: TransitionMode.allCases.map { .init(value: $0, label: $0.label) },
                selection: value.mode
            ) { mode in
                previous[value.mode] = value
                onChange(previous[mode] ?? value.switching(to: mode))
            }.dialRowSeparator()

            switch value {
            case let .easing(duration, bezier):
                DialSliderRow(title: "x1", value: bezier.x1, range: 0...1, step: 0.01, unit: nil, source: source.component(.x1)) {
                    onComponentChange(.x1($0))
                }
                DialSliderRow(title: "y1", value: bezier.y1, range: -1...2, step: 0.01, unit: nil, source: source.component(.y1)) {
                    onComponentChange(.y1($0))
                }
                DialSliderRow(title: "x2", value: bezier.x2, range: 0...1, step: 0.01, unit: nil, source: source.component(.x2)) {
                    onComponentChange(.x2($0))
                }
                DialSliderRow(title: "y2", value: bezier.y2, range: -1...2, step: 0.01, unit: nil, source: source.component(.y2)) {
                    onComponentChange(.y2($0))
                }
                DialSliderRow(title: "Duration", value: duration, range: 0.1...2, step: 0.05, unit: "s", source: source.component(.duration)) {
                    onComponentChange(.duration($0))
                }
                DialBezierRow(bezier: bezier) {
                    onComponentChange(.bezier($0))
                }
            case let .spring(spring):
                switch spring {
                case let .time(duration, bounce):
                    DialSliderRow(title: "Duration", value: duration, range: 0.1...1, step: 0.05, unit: "s", source: source.component(.duration)) {
                        onComponentChange(.duration($0))
                    }
                    DialSliderRow(title: "Bounce", value: bounce, range: 0...1, step: 0.05, unit: nil, source: source.component(.bounce)) {
                        onComponentChange(.bounce($0))
                    }
                case let .physics(stiffness, damping, mass):
                    DialSliderRow(title: "Stiffness", value: stiffness, range: InspectorMotionParameters.stiffnessRange, step: InspectorMotionParameters.stiffnessStep, unit: nil, source: source.component(.stiffness)) {
                        onComponentChange(.stiffness($0))
                    }
                    DialSliderRow(title: "Damping", value: damping, range: 1...100, step: 1, unit: nil, source: source.component(.damping)) {
                        onComponentChange(.damping($0))
                    }
                    DialSliderRow(title: "Mass", value: mass, range: 0.1...10, step: 0.1, unit: nil, source: source.component(.mass)) {
                        onComponentChange(.mass($0))
                    }
                }
            }
        }
    }
}

private struct DialBezierRow: View {
    let bezier: DialKitBezierValue
    let onChange: (DialKitBezierValue) -> Void

    @State private var draft: String
    @FocusState private var isFocused: Bool

    init(bezier: DialKitBezierValue, onChange: @escaping (DialKitBezierValue) -> Void) {
        self.bezier = bezier
        self.onChange = onChange
        self._draft = State(initialValue: Self.format(bezier))
    }

    var body: some View {
        HStack(spacing: 12) {
            Text("Bezier")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DialTheme.textLabel)

            TextField("0.25, 0.1, 0.25, 1", text: $draft)
                .textFieldStyle(.plain)
                .font(DialMetrics.readout)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(DialTheme.textLabel)
                .focused($isFocused)
                .onSubmit(commit)
                .onChange(of: isFocused) { _, focused in
                    if !focused { commit() }
                }
                .onChange(of: Self.format(bezier)) { _, newValue in
                    guard !isFocused else { return }
                    draft = newValue
                }
        }
        .frame(height: DialMetrics.rowHeight)
        .padding(.horizontal, DialMetrics.rowInset)
        .background(DialRowBackground())
    }

    private func commit() {
        let next = InspectorDraft.bezier(draft, fallback: bezier)
        draft = Self.format(next)
        if next != bezier { onChange(next) }
    }

    private static func format(_ bezier: DialKitBezierValue) -> String {
        [bezier.x1, bezier.y1, bezier.x2, bezier.y2]
            .map { formatted($0, step: 0.01, unit: nil) }
            .joined(separator: ", ")
    }
}

private struct SpringVisualization: View {
    let spring: DialKitSpringValue

    var body: some View {
        Canvas { context, size in
            let width = size.width
            let height = size.height
            let points = generateCurve(in: width, height: height)

            drawGrid(in: size, context: &context)

            var midpoint = Path()
            midpoint.move(to: CGPoint(x: 0, y: height / 2))
            midpoint.addLine(to: CGPoint(x: width, y: height / 2))
            context.stroke(midpoint, with: .color(DialTheme.ink.opacity(0.15)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

            var curve = Path()
            curve.addLines(points)
            context.stroke(curve, with: .color(DialTheme.ink.opacity(0.62)), lineWidth: 2)
        }
        .background(DialRowBackground())
    }

    private func generateCurve(in width: CGFloat, height: CGFloat) -> [CGPoint] {
        let physics = spring.resolvedPhysics
        let steps = 100
        let duration = 2.0
        let rawValues = (0...steps).map { index in
            let time = Double(index) * duration / Double(steps)
            return (time: time, value: SpringResponse.position(
                at: time, stiffness: physics.stiffness,
                damping: physics.damping, mass: physics.mass
            ))
        }

        let values = rawValues.map(\.value)
        let minValue = values.min() ?? 0
        let maxValue = values.max() ?? 1
        let valueRange = max(maxValue - minValue, 0.001)

        return rawValues.map { point in
            let x = CGFloat(point.time / duration) * width
            let normalized = (point.value - minValue) / valueRange
            let y = height - CGFloat(normalized) * height * 0.6 - height * 0.2
            return CGPoint(x: x, y: y)
        }
    }
}

private struct EasingVisualization: View {
    let bezier: DialKitBezierValue
    let onChange: (DialKitBezierValue) -> Void
    @State private var first: Bool?
    @State private var original: DialKitBezierValue?
    @State private var cancelled = false
    @FocusState private var focused: Bool?


    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let a = CGPoint(x: bezier.x1 * size.width, y: (1 - bezier.y1) * size.height)
            let b = CGPoint(x: bezier.x2 * size.width, y: (1 - bezier.y2) * size.height)
            Canvas { context, size in
                drawGrid(in: size, context: &context)
                var handles = Path()
                handles.addLines([.init(x: 0, y: size.height), a])
                handles.move(to: .init(x: size.width, y: 0))
                handles.addLine(to: b)
                context.stroke(handles, with: .color(DialTheme.ink.opacity(0.4)), lineWidth: 1)
                var curve = Path()
                curve.addLines(easingPoints(in: size))
                context.stroke(curve, with: .color(DialTheme.ink.opacity(0.7)), lineWidth: 2)
                for p in [a, b] {
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(DialTheme.ink))
                }
            }
            .contentShape(Rectangle())
            .overlay {
                ForEach([true, false], id: \.self) { handle in
                    Circle().fill(focused == handle ? DialTheme.surfaceActive : .clear)
                        .frame(width: 16, height: 16)
                        .focusable()
                        .focused($focused, equals: handle)
                        .focusEffectDisabled()
                        .accessibilityLabel(handle ? "First easing handle" : "Second easing handle")
                        .onKeyPress { adjust($0, first: handle) }
                        .position(handle ? a : b)
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard !cancelled else { return }
                if original == nil { original = bezier }
                let p = drag.startLocation
                let useFirst = first ?? (hypot(a.x - p.x, a.y - p.y) < hypot(b.x - p.x, b.y - p.y))
                first = useFirst
                focused = useFirst
                let x = DialNumber.round(drag.location.x / max(1, size.width), step: 0.01, within: 0...1)
                let y = DialNumber.round(1 - drag.location.y / max(1, size.height), step: 0.01, within: -1...2)
                onChange(useFirst ? bezier.updating(x1: x, y1: y) : bezier.updating(x2: x, y2: y))
            }.onEnded { _ in first = nil; cancelled = false; original = nil })
        }
        .padding(7)
        .background(DialRowBackground())
    }

    private func adjust(_ press: KeyPress, first: Bool) -> KeyPress.Result {
        let step = press.modifiers.contains(.shift) ? 0.1 : 0.01
        var x = first ? bezier.x1 : bezier.x2
        var y = first ? bezier.y1 : bezier.y2
        switch press.key {
        case .escape:
            guard let original else { return .ignored }
            cancelled = true
            onChange(original)
            return .handled
        case .leftArrow: x -= step
        case .rightArrow: x += step
        case .upArrow: y += step
        case .downArrow: y -= step
        default: return .ignored
        }
        x = DialNumber.round(x, step: 0.01, within: 0...1)
        y = DialNumber.round(y, step: 0.01, within: -1...2)
        onChange(first ? bezier.updating(x1: x, y1: y) : bezier.updating(x2: x, y2: y))
        return .handled
    }

    private func easingPoints(in size: CGSize) -> [CGPoint] {
        (0...80).map { index in
            let t = CGFloat(index) / 80
            let point = cubicPoint(for: t)
            return CGPoint(x: point.x * size.width, y: size.height - point.y * size.height)
        }
    }

    private func cubicPoint(for t: CGFloat) -> CGPoint {
        CGPoint(
            x: cubic(t, 0, CGFloat(bezier.x1), CGFloat(bezier.x2), 1),
            y: cubic(t, 0, CGFloat(bezier.y1), CGFloat(bezier.y2), 1)
        )
    }

    private func cubic(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
        let mt = 1 - t
        return mt * mt * mt * a
            + 3 * mt * mt * t * b
            + 3 * mt * t * t * c
            + t * t * t * d
    }
}

private func drawGrid(in size: CGSize, context: inout GraphicsContext) {
    for index in 1..<4 {
        let horizontalY = (size.height / 4) * CGFloat(index)
        let verticalX = (size.width / 4) * CGFloat(index)

        var horizontal = Path()
        horizontal.move(to: CGPoint(x: 0, y: horizontalY))
        horizontal.addLine(to: CGPoint(x: size.width, y: horizontalY))
        context.stroke(horizontal, with: .color(DialTheme.ink.opacity(0.08)), lineWidth: 1)

        var vertical = Path()
        vertical.move(to: CGPoint(x: verticalX, y: 0))
        vertical.addLine(to: CGPoint(x: verticalX, y: size.height))
        context.stroke(vertical, with: .color(DialTheme.ink.opacity(0.08)), lineWidth: 1)
    }
}

enum SpringMode: String, CaseIterable, Hashable {
    case simple
    case advanced

    var label: String {
        switch self {
        case .simple:
            return "Time"
        case .advanced:
            return "Physics"
        }
    }
}

enum TransitionMode: String, CaseIterable, Hashable {
    case easing
    case simple
    case advanced

    var label: String {
        switch self {
        case .easing:
            return "Easing"
        case .simple:
            return "Time"
        case .advanced:
            return "Physics"
        }
    }
}

extension DialKitSpringValue {
    var mode: SpringMode {
        switch self {
        case .time:
            return .simple
        case .physics:
            return .advanced
        }
    }

    var durationHint: Double {
        switch self {
        case let .time(duration, _):
            return duration
        case .physics:
            return 0.3
        }
    }

    func switching(to mode: SpringMode) -> DialKitSpringValue {
        switch (self, mode) {
        case let (.time(duration, bounce), .simple):
            return .time(duration: duration, bounce: bounce)
        case let (.physics(stiffness, damping, mass), .advanced):
            return .physics(stiffness: stiffness, damping: damping, mass: mass)
        case (.time, .advanced):
            return .physics(stiffness: 200, damping: 25, mass: 1)
        case (.physics, .simple):
            return .time(duration: 0.3, bounce: 0.2)
        }
    }
}

extension DialKitTransitionValue {
    var mode: TransitionMode {
        switch self {
        case .easing:
            return .easing
        case let .spring(spring):
            return spring.mode == .simple ? .simple : .advanced
        }
    }

    func switching(to mode: TransitionMode) -> DialKitTransitionValue {
        switch mode {
        case .easing:
            switch self {
            case let .easing(duration, bezier):
                return .easing(duration: duration, bezier: bezier)
            case let .spring(spring):
                return .easing(duration: spring.durationHint, bezier: .standard)
            }
        case .simple:
            switch self {
            case let .easing(duration, _):
                return .spring(.time(duration: DialMotionDefaults.springDuration(from: duration), bounce: 0.2))
            case let .spring(spring):
                return .spring(spring.switching(to: .simple))
            }
        case .advanced:
            switch self {
            case .easing:
                return .spring(.physics(stiffness: 200, damping: 25, mass: 1))
            case let .spring(spring):
                return .spring(spring.switching(to: .advanced))
            }
        }
    }
}

private extension DialKitBezierValue {
    func updating(x1: Double? = nil, y1: Double? = nil, x2: Double? = nil, y2: Double? = nil) -> DialKitBezierValue {
        DialKitBezierValue(
            x1: x1 ?? self.x1,
            y1: y1 ?? self.y1,
            x2: x2 ?? self.x2,
            y2: y2 ?? self.y2
        )
    }
}

private func copyTextToPasteboard(_ text: String) {
    #if canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

private func color(from hex: String) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    let expanded: String
    if cleaned.count == 3 || cleaned.count == 4 {
        expanded = cleaned.map { "\($0)\($0)" }.joined()
    } else {
        expanded = cleaned
    }

    var hexValue: UInt64 = 0
    guard Scanner(string: expanded).scanHexInt64(&hexValue) else {
        return Color(.sRGB, white: 0.13, opacity: 1)
    }

    switch expanded.count {
    case 6:
        return Color(
            red: Double((hexValue >> 16) & 0xFF) / 255,
            green: Double((hexValue >> 8) & 0xFF) / 255,
            blue: Double(hexValue & 0xFF) / 255
        )
    case 8:
        return Color(
            red: Double((hexValue >> 24) & 0xFF) / 255,
            green: Double((hexValue >> 16) & 0xFF) / 255,
            blue: Double((hexValue >> 8) & 0xFF) / 255,
            opacity: Double(hexValue & 0xFF) / 255
        )
    default:
        return Color(.sRGB, white: 0.13, opacity: 1)
    }
}

#if canImport(AppKit)
private func nsColor(from hex: String) -> NSColor {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    let expanded: String
    if cleaned.count == 3 || cleaned.count == 4 {
        expanded = cleaned.map { "\($0)\($0)" }.joined()
    } else {
        expanded = cleaned
    }

    var hexValue: UInt64 = 0
    guard Scanner(string: expanded).scanHexInt64(&hexValue) else {
        return NSColor(deviceWhite: 0.13, alpha: 1)
    }

    switch expanded.count {
    case 6:
        return NSColor(
            deviceRed: CGFloat((hexValue >> 16) & 0xFF) / 255,
            green: CGFloat((hexValue >> 8) & 0xFF) / 255,
            blue: CGFloat(hexValue & 0xFF) / 255,
            alpha: 1
        )
    case 8:
        return NSColor(
            deviceRed: CGFloat((hexValue >> 24) & 0xFF) / 255,
            green: CGFloat((hexValue >> 16) & 0xFF) / 255,
            blue: CGFloat((hexValue >> 8) & 0xFF) / 255,
            alpha: CGFloat(hexValue & 0xFF) / 255
        )
    default:
        return NSColor(deviceWhite: 0.13, alpha: 1)
    }
}

private func hexString(from color: NSColor) -> String? {
    guard let color = color.usingColorSpace(.deviceRGB) else {
        return nil
    }

    let red = Int(round(color.redComponent * 255))
    let green = Int(round(color.greenComponent * 255))
    let blue = Int(round(color.blueComponent * 255))
    let alpha = Int(round(color.alphaComponent * 255))
    if alpha < 255 {
        return String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)
    }

    return String(format: "#%02X%02X%02X", red, green, blue)
}
#endif

private func hexString(from color: Color) -> String? {
#if canImport(AppKit)
    return hexString(from: NSColor(color))
#else
    return nil
#endif
}
