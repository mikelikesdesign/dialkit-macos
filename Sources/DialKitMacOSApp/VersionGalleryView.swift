import AppKit
import SwiftUI
import DialkitmacOSProtocol
import DialkitmacOSVersionUI

private struct VersionEntry: Identifiable {
    let presetID: UUID?
    let name: String
    var id: String { presetID?.uuidString ?? "base" }
}

struct VersionGalleryView: View {
    @EnvironmentObject private var service: DialKitInspectorService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    let panel: DialKitPanelSnapshot
    @AppStorage("dialkit.inspector.versionsMenu") private var usesMenu = false
    @State private var focusedEntry: String?
    @State private var saving = false
    @State private var countBeforeSave = 0
    @State private var width: CGFloat = 320
    @State private var pendingArrival: String?
    @State private var arrivalLanded = false
    @State private var frames: [String: CGRect] = [:]
    @State private var flight = VersionSaveFlight()

    private var overview: Bool { service.versionOverviewPanelID == panel.id }
    private var entries: [VersionEntry] {
        [VersionEntry(presetID: nil, name: panel.baseVersionName ?? "Version 1")]
        + panel.presets.map { VersionEntry(presetID: $0.id, name: $0.name) }
    }
    private var thumbnailWidth: CGFloat { max(1, (width - 2 * DialMetrics.rowGap) / 3) }
    private var documentWidth: CGFloat { CGFloat(max(3, entries.count)) * (thumbnailWidth + DialMetrics.rowGap) - DialMetrics.rowGap }
    private let stripHeight = DialMetrics.rowHeight
    private var revealID: String { focusedEntry ?? panel.activePresetID?.uuidString ?? "base" }
    private var selectedThumbnailRect: CGRect {
        let index = entries.firstIndex { $0.id == revealID } ?? 0
        return CGRect(x: CGFloat(index) * (thumbnailWidth + DialMetrics.rowGap), y: 0, width: thumbnailWidth, height: stripHeight)
    }

    var body: some View {
        VStack(spacing: DialMetrics.rowGap) {
            SaveChangesButtons(panel: panel, disabled: overview)
            if usesMenu || panel.supportsVersionGallery != true {
                classicMenu
            } else {
                HStack(spacing: DialMetrics.rowGap) {
                    versionActions
                    strip
                }
            }
        }
        .contextMenu { Toggle("Classic version menu", isOn: $usesMenu) }
        .onChange(of: service.thumbnailRevision) { _, _ in beginFlightIfReady() }
        .onChange(of: frames) { _, _ in beginFlightIfReady() }
        .onChange(of: pendingArrival) { _, _ in beginFlightIfReady() }
        .task(id: saving) {
            guard saving else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { saving = false; pendingArrival = nil }
        }
        .onDisappear { flight.cancel() }
    }

    private var versionActions: some View {
        HStack(spacing: 0) {
            Button {
                service.setVersionOverview(panelID: panel.id, isPresented: !overview, dark: colorScheme == .dark)
            } label: {
                HStack(spacing: 4) {
                    VersionGridIcon().frame(width: 14, height: 14)
                    Text(entries.count, format: .number).font(DialMetrics.readout)
                }
                .padding(.horizontal, 6)
                .frame(minWidth: 41)
            }
            .buttonStyle(VersionActionStyle(selected: overview, compact: true))
            .disabled(saving || panel.supportsAppVersionOverview != true)
            .accessibilityLabel("All versions (\(entries.count))")
            .help(panel.supportsAppVersionOverview == true ? "All versions (\(entries.count))" : "Rebuild the connected app to use the version overview")

            Button {
                countBeforeSave = panel.presets.count
                saving = true
                service.savePreset(panelID: panel.id, name: "")
            } label: {
                Image(systemName: "plus").frame(width: 25)
            }
            .buttonStyle(VersionActionStyle(compact: true))
            .disabled(overview || saving)
            .accessibilityLabel("New version")
            .help("New version")
            .overlay(alignment: .leading) {
                Rectangle().fill(DialTheme.border).frame(width: 1, height: 22).allowsHitTesting(false)
            }
        }
        .fixedSize()
        .background(DialTheme.surface, in: .rect(cornerRadius: 7))
    }

    private var strip: some View {
        ContainedVersionScrollView(documentWidth: documentWidth, selectedID: revealID, selectedRect: selectedThumbnailRect) {
            HStack(spacing: DialMetrics.rowGap) {
                ForEach(entries) { entry in
                    thumbnail(entry).frame(width: thumbnailWidth).id(entry.id)
                }
                ForEach(0..<max(0, 3 - entries.count), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: DialMetrics.thumbnailRadius)
                        .strokeBorder(DialTheme.borderHover, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        .frame(width: thumbnailWidth)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .environment(\.colorScheme, colorScheme)
            .focusEffectDisabled()
        }
        .frame(height: stripHeight)
        .background(GeometryReader { geometry in
            Color.clear.onChange(of: geometry.size.width, initial: true) { _, value in width = value }
        })
        .onChange(of: panel.activePresetID) { _, _ in focusedEntry = nil }
        .onChange(of: panel.presets.count) { _, count in
            focusedEntry = nil
            if saving && count > countBeforeSave { pendingArrival = panel.presets.last?.id.uuidString }
        }
    }

    private func beginFlightIfReady() {
        guard saving, let key = pendingArrival,
              let response = service.versionThumbnails[panel.id]?[key] else { return }
        guard !reduceMotion, let data = response.data else {
            saving = false
            pendingArrival = nil
            return
        }
        guard let target = frames[key] else { return }
        saving = false
        arrivalLanded = false
        flight.start(data: data, source: service.versionCaptureFrame, target: target, onLanding: {
            arrivalLanded = true
        }, onComplete: { pendingArrival = nil })
    }

    private func select(_ id: UUID?) {
        guard !saving, overview || id != panel.activePresetID else { return }
        if let id { service.loadPreset(panelID: panel.id, presetID: id) }
        else { service.clearActivePreset(panelID: panel.id) }
    }

    private func thumbnail(_ entry: VersionEntry) -> some View {
        VersionThumbnail(entry: entry, data: service.thumbnail(panelID: panel.id, presetID: entry.presetID),
                         selected: !overview && entry.presetID == panel.activePresetID,
                         hideImage: pendingArrival == entry.id && !arrivalLanded,
                         hideLabel: pendingArrival == entry.id,
                         keyboardFocus: $focusedEntry,
                         navigate: { key in
                             let all = entries
                             guard let i = all.firstIndex(where: { $0.id == entry.id }) else { return }
                             let next: Int
                             switch key {
                             case .home: next = 0
                             case .end: next = all.count - 1
                             case .leftArrow, .upArrow: next = i - 1
                             default: next = i + 1
                             }
                             focusedEntry = all[max(0, min(next, all.count - 1))].id
                         },
                         select: { select(entry.presetID) },
                         rename: { service.renameVersion(panelID: panel.id, presetID: entry.presetID, name: $0) },
                         delete: overview || saving ? nil : entry.presetID.map { id in { service.deletePreset(panelID: panel.id, presetID: id) } },
                         frame: { frames[entry.id] = $0 })
    }

    private var classicMenu: some View {
        Menu {
            ForEach(entries) { entry in
                Button { select(entry.presetID) } label: {
                    if entry.presetID == panel.activePresetID { Label(entry.name, systemImage: "checkmark") }
                    else { Text(entry.name) }
                }
            }
            Divider()
            Button("New version") { service.savePreset(panelID: panel.id, name: "") }.disabled(overview)
            if let id = panel.activePresetID {
                Button("Delete Current Version", role: .destructive) { service.deletePreset(panelID: panel.id, presetID: id) }
            }
        } label: {
            Text(entries.first { $0.presetID == panel.activePresetID }?.name ?? "V1")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .padding(.horizontal, DialMetrics.rowInset)
        .frame(height: DialMetrics.rowHeight)
        .background(DialRowBackground())
    }
}

struct VersionActionStyle: ButtonStyle {
    var selected = false
    var inverted = false
    var compact = false
    var height = DialMetrics.rowHeight
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let active = enabled && (hovered || configuration.isPressed)
        let fill = inverted ? DialTheme.ink.opacity(active ? 0.8 : 1)
            : compact ? (active || selected ? DialTheme.surfaceActive : Color.clear)
            : active ? DialTheme.quietHover : DialTheme.quiet
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(inverted ? DialTheme.panelBackground : DialTheme.textPrimary)
            .frame(height: height)
            .contentShape(Rectangle())
            .background(fill, in: .rect(cornerRadius: compact ? 7 : DialMetrics.rowRadius))
            .opacity(enabled ? 1 : inverted ? 0.68 : 0.35)
            .onHover { hovered = $0 }
            .animation(.easeInOut(duration: 0.15), value: hovered)
    }
}

private struct VersionGridIcon: View {
    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<2) { _ in
                HStack(spacing: 2) {
                    ForEach(0..<2) { _ in RoundedRectangle(cornerRadius: 1).fill(DialTheme.icon) }
                }
            }
        }
    }
}

private struct VersionThumbnail: View {
    let entry: VersionEntry
    let data: Data?
    let selected: Bool
    let hideImage: Bool
    let hideLabel: Bool
    @Binding var keyboardFocus: String?
    let navigate: (KeyEquivalent) -> Void
    let select: () -> Void
    let rename: (String) -> Void
    let delete: (() -> Void)?
    let frame: (CGRect) -> Void
    @State private var hovered = false
    @State private var renameRequest = 0
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DialMetrics.thumbnailRadius)
        ZStack(alignment: .bottomLeading) {
            Button(action: select) {
                VersionImage(data: data, alignment: .center)
                    .overlay {
                        LinearGradient(stops: [
                            .init(color: .black.opacity(0.8), location: 0),
                            .init(color: .black.opacity(0.53), location: 0.26),
                            .init(color: .clear, location: 0.58)
                        ], startPoint: .bottom, endPoint: .top)
                    }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(selected ? Color.white : hovered ? DialTheme.borderHover : DialTheme.border,
                                                lineWidth: selected ? 2 : 1))
                    .overlay {
                        if focused {
                            shape.inset(by: 2).strokeBorder(DialTheme.textInputFocusRing,
                                                           style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        }
                    }
                    .opacity(hideImage ? 0 : 1)
            }
            .buttonStyle(ThumbnailPressStyle())
            .focusable()
            .focused($focused)
            .onChange(of: keyboardFocus) { _, id in
                if id == entry.id { focused = true }
            }
            .onChange(of: focused) { _, active in
                if active { keyboardFocus = entry.id }
                else if keyboardFocus == entry.id { keyboardFocus = nil }
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { key in
                navigate(key.key)
                return .handled
            }
            .onKeyPress(.return) { select(); return .handled }
            .onKeyPress(KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!))) {
                renameRequest += 1
                return .handled
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { renameRequest += 1 })
            .accessibilityLabel("Load \(entry.name)\(selected ? ", selected" : "")")
            .background(VersionSlotReader(onFrame: frame))
            .overlay(alignment: .topTrailing) {
                if let delete {
                    Button(role: .destructive, action: delete) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 14, height: 14)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .opacity(hovered || focused ? 1 : 0)
                    .padding(1)
                    .accessibilityLabel("Delete \(entry.name)")
                }
            }
            VersionNameField(name: entry.name, selected: selected, renameRequest: renameRequest, rename: rename)
                .padding(.horizontal, 5).padding(.bottom, 3)
                .opacity(hideLabel ? 0 : 1)
        }
        .onHover { hovered = $0 }
        .accessibilityElement(children: .contain)
        .contextMenu {
            Button("Rename") { renameRequest += 1 }
            if let delete { Button("Delete Version", role: .destructive, action: delete) }
        }
    }
}

private struct ThumbnailPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
    }
}
