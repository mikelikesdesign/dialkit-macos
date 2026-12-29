import DialkitmacOSProtocol
import SwiftUI

struct DialPanelTools: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panelID: UUID
    var speed: Double?
    var showTools = true
    var folder: String?

    var body: some View {
        HStack(spacing: 0) {
            if let speed {
                Button {
                    service.command(.cycleSpeed, panelID: panelID)
                } label: {
                    Text(speed == 1 ? "100%" : speed == 0.25 ? "25%" : "5%")
                        .font(DialMetrics.readout).frame(width: 42, height: 26)
                }
                .help("Cycle playback speed for progress and timelines")
            }
            if showTools {
                Button { service.command(.randomize(folder: folder), panelID: panelID) } label: {
                    Image(systemName: "dice").frame(width: 24, height: 24)
                }.help("Randomize unlocked controls")
                Button { service.command(.reset(folder: folder), panelID: panelID) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 24, height: 24)
                }.help("Reset unlocked controls to defaults")
            }
        }
        .buttonStyle(PanelToolStyle())
        .font(.system(size: 13, weight: .medium))
    }
}

private struct PanelToolStyle: ButtonStyle {
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hover ? DialTheme.textRoot : DialTheme.icon)
            .background(hover || configuration.isPressed ? DialTheme.surfaceActive : .clear, in: .rect(cornerRadius: 5))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

struct DialControlTools: ViewModifier {
    @EnvironmentObject private var service: DialKitInspectorService
    let panelID: UUID
    let control: DialKitControlSnapshot
    @FocusState private var groupFocused: Bool

    private var badge: DialShortcutBadge? {
        guard let spec = service.snapshot?.panels.first(where: { $0.id == panelID })?.shortcut(for: control.path)
        else { return nil }
        switch control.kind {
        case .slider: return DialShortcutBadge(path: control.path, spec: spec, slider: true)
        case .toggle, .action: return DialShortcutBadge(path: control.path, spec: spec, slider: false)
        default: return nil
        }
    }

    @State private var hovering = false

    @ViewBuilder func body(content: Content) -> some View {
        if let locks = service.snapshot?.panels.first(where: { $0.id == panelID })?.lockedPaths {
            switch control.kind {
            case .monitor: content
            case .action: content.environment(\.dialShortcutBadge, badge)
            case .group:
                content.overlay(alignment: .topTrailing) {
                    DialPanelTools(panelID: panelID, folder: control.path)
                        .padding(.top, 6).padding(.trailing, 24)
                        .opacity(hovering || groupFocused ? 1 : 0)
                        .allowsHitTesting(hovering || groupFocused)
                }
                .focused($groupFocused)
                .onHover { hovering = $0 }
            default:
                let locked = locks.contains(control.path)
                HStack(spacing: 4) {
                    content.environment(\.dialShortcutBadge, badge)
                        .disabled(locked).allowsHitTesting(!locked).opacity(locked ? 0.5 : 1)
                    if locked {
                        Button { setLock(false) } label: {
                            Image(systemName: "lock.fill").frame(width: 28, height: 32)
                        }.buttonStyle(.plain).help("Unlock " + control.label)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if hovering && !locked {
                        Button { setLock(true) } label: {
                            Image(systemName: "lock.open").font(.system(size: 11))
                                .frame(width: 22, height: 24)
                                .background(DialTheme.panelBackground, in: .rect(cornerRadius: 5))
                        }.buttonStyle(.plain).offset(x: 2, y: 6).help("Lock " + control.label)
                    }
                }
                .onHover { hovering = $0 }
                .contextMenu {
                    Button(locked ? "Unlock " + control.label : "Lock " + control.label) { setLock(!locked) }
                    Button("Reset to defaults") {
                        service.command(.reset(folder: control.path), panelID: panelID)
                    }.disabled(locked)
                }
            }
        } else { content }
    }

    private func setLock(_ locked: Bool) {
        service.command(.lock(path: control.path, locked: locked), panelID: panelID)
    }
}

struct MotionFieldTools: ViewModifier {
    @EnvironmentObject private var service: DialKitInspectorService
    let source: DialSliderValueSource
    let title: String
    @State private var hovering = false

    @ViewBuilder func body(content: Content) -> some View {
        if source.field != .value, let panel = service.snapshot?.panels.first(where: { $0.id == source.panelID }),
           panel.timeline == nil, let locks = panel.lockedPaths {
            let path = source.path + "." + source.field.rawValue
            let locked = locks.contains(path)
            let label = (locked ? "Unlock " : "Lock ") + title
            let toggle = { service.command(.lock(path: path, locked: !locked), panelID: source.panelID) }
            content
                .disabled(locked)
                .allowsHitTesting(!locked)
                .opacity(locked ? 0.5 : 1)
                .overlay(alignment: .leading) {
                    if locked || hovering {
                        Button(action: toggle) {
                            Image(systemName: locked ? "lock.fill" : "lock.open")
                                .font(.system(size: 10))
                                .frame(width: 18, height: 24)
                                .background(DialTheme.panelBackground, in: .rect(cornerRadius: 5))
                        }.buttonStyle(.plain).offset(x: 2).help(label)
                    }
                }
                .onHover { hovering = $0 }
                .contextMenu { Button(label, action: toggle) }
        } else { content }
    }
}
