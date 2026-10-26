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
    @State private var copied = false
    @State private var copying = false
    @State private var copyError: String?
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
    private var aspect: CGFloat {
        let data = service.thumbnail(panelID: panel.id, presetID: panel.activePresetID)
            ?? service.thumbnail(panelID: panel.id, presetID: nil)
        guard let image = VersionPreviewDecoder.image(data) else { return 1.6 }
        return max(0.1, CGFloat(image.width) / CGFloat(image.height))
    }
    private var rowHeight: CGFloat { max(1, (width - 16) / 3) / aspect + 20 }
    private var documentHeight: CGFloat {
        CGFloat((entries.count + 2) / 3) * (rowHeight + 10) - 10 + 4
    }
    private var stripHeight: CGFloat { min(documentHeight, rowHeight * 2.5 + 4) }
    private var selectedThumbnailRect: CGRect {
        let index = entries.firstIndex { $0.presetID == panel.activePresetID } ?? 0
        return CGRect(x: 0, y: CGFloat(index / 3) * (rowHeight + 10) + 2, width: 1, height: rowHeight)
    }

    var body: some View {
        VStack(spacing: 10) {
            Button {
                copying = true
            } label: {
                Label {
                    Text(copying ? "Copying…" : copied ? "Copied" : "Copy parameters")
                } icon: {
                    CopyParametersIcon(copied: copied)
                }
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(VersionActionStyle(inverted: true))
            .help("Copy current values and instructions for applying them as Swift defaults")
            .disabled(overview || copying)
            .task(id: copying) {
                guard copying else { return }
                defer { copying = false }
                do {
                    let text = try await service.requestCopyInstruction(for: panel)
                    try Task.checkCancellation()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                } catch is CancellationError {
                } catch { copyError = error.localizedDescription }
            }
            .alert("Could not copy parameters", isPresented: Binding(get: { copyError != nil }, set: { if !$0 { copyError = nil } })) {
                Button("OK", role: .cancel) { copyError = nil }
            } message: { Text(copyError ?? "") }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.4))
                if !Task.isCancelled { copied = false }
            }

            Rectangle().fill(.primary.opacity(0.10)).frame(height: 1).padding(.vertical, 2)

            if usesMenu || panel.supportsVersionGallery != true {
                classicMenu
            } else {
                HStack(spacing: 6) {
                    Button {
                        countBeforeSave = panel.presets.count
                        saving = true
                        service.savePreset(panelID: panel.id, name: "")
                    } label: {
                        Label("Save version", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(VersionActionStyle(primary: true))
                    .disabled(overview || saving)
                    .help("Save the current values and a preview")

                    if !panel.presets.isEmpty {
                        Button {
                            service.setVersionOverview(panelID: panel.id, isPresented: !overview, dark: colorScheme == .dark)
                        } label: {
                            VersionGridIcon().frame(width: 14, height: 14).frame(width: 32)
                        }
                        .buttonStyle(VersionActionStyle(selected: overview))
                        .disabled(panel.supportsAppVersionOverview != true)
                        .accessibilityLabel("All versions (\(entries.count))")
                        .help(panel.supportsAppVersionOverview == true ? "All versions (\(entries.count))" : "Rebuild the connected app to use the version overview")
                    }
                }
                if !panel.presets.isEmpty {
                    ContainedVersionScrollView(
                        documentHeight: documentHeight,
                        selectedID: panel.activePresetID?.uuidString ?? "base",
                        selectedRect: selectedThumbnailRect
                    ) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3),
                                  alignment: .leading, spacing: 10) {
                            ForEach(entries) { entry in
                                thumbnail(entry).id(entry.id)
                            }
                        }
                        .padding(2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .environment(\.colorScheme, colorScheme)
                    }
                    .frame(height: stripHeight)
                    .onChange(of: panel.activePresetID) { _, id in
                        if saving && panel.presets.count > countBeforeSave { pendingArrival = id?.uuidString }
                    }
                    .onChange(of: panel.presets.count) { _, count in
                        if saving && count > countBeforeSave { pendingArrival = panel.activePresetID?.uuidString }
                    }
                }
                Rectangle().fill(.primary.opacity(0.10)).frame(height: 1).padding(.top, 2)
            }


        }
        .background(GeometryReader { geometry in
            Color.clear.onChange(of: geometry.size.width, initial: true) { _, value in width = value }
        })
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

    private func beginFlightIfReady() {
        guard saving, let key = pendingArrival, let id = UUID(uuidString: key),
              let data = service.thumbnail(panelID: panel.id, presetID: id), let target = frames[key] else { return }
        saving = false
        arrivalLanded = false
        guard !reduceMotion else { pendingArrival = nil; return }
        flight.start(data: data, source: service.versionCaptureFrame, target: target, onLanding: {
            arrivalLanded = true
        }, onComplete: { pendingArrival = nil })
    }

    private func select(_ id: UUID?) {
        if let id { service.loadPreset(panelID: panel.id, presetID: id) }
        else { service.clearActivePreset(panelID: panel.id) }
    }

    private func thumbnail(_ entry: VersionEntry) -> some View {
        VersionThumbnail(entry: entry, data: service.thumbnail(panelID: panel.id, presetID: entry.presetID),
                         aspect: aspect, selected: !overview && entry.presetID == panel.activePresetID,
                         hideImage: pendingArrival == entry.id && !arrivalLanded,
                         hideLabel: pendingArrival == entry.id,
                         select: { select(entry.presetID) },
                         rename: { service.renameVersion(panelID: panel.id, presetID: entry.presetID, name: $0) },
                         delete: entry.presetID.map { id in { service.deletePreset(panelID: panel.id, presetID: id) } },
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
        .padding(8)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct VersionActionStyle: ButtonStyle {
    var primary = false
    var selected = false
    var inverted = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(inverted ? (scheme == .dark ? Color.black : .white) : Color.primary.opacity(primary || hovered || selected ? 1 : 0.7))
            .frame(height: 32)
            .background(inverted ? Color.primary.opacity(hovered ? 0.88 : 1) : Color.primary.opacity(configuration.isPressed || selected ? 0.11 : hovered ? 0.08 : 0.05),
                        in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.35)
            .onHover { hovered = $0 }
            .animation(.easeInOut(duration: 0.15), value: hovered)
    }
}

private struct VersionGridIcon: View {
    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<2) { _ in
                HStack(spacing: 2) {
                    ForEach(0..<2) { _ in RoundedRectangle(cornerRadius: 1).fill(.primary) }
                }
            }
        }
    }
}

private struct VersionThumbnail: View {
    let entry: VersionEntry
    let data: Data?
    let aspect: CGFloat
    let selected: Bool
    let hideImage: Bool
    let hideLabel: Bool
    let select: () -> Void
    let rename: (String) -> Void
    let delete: (() -> Void)?
    let frame: (CGRect) -> Void
    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: select) {
                VersionImage(data: data).aspectRatio(aspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(selected || focused ? 0.9 : hovered ? 0.2 : 0.1), lineWidth: focused ? 2 : selected ? 1.5 : 1))
                    .opacity(hideImage ? 0 : 1)
            }
            .buttonStyle(ThumbnailPressStyle())
            .focused($focused)
            .accessibilityLabel("Load \(entry.name)\(selected ? ", selected" : "")")
            .background(VersionSlotReader(onFrame: frame))
            .overlay(alignment: .topTrailing) {
                if let delete {
                    Button(role: .destructive, action: delete) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 16, height: 16)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .opacity(hovered || focused ? 1 : 0)
                    .padding(3)
                    .accessibilityLabel("Delete \(entry.name)")
                }
            }
            VersionNameField(name: entry.name, selected: selected, rename: rename)
                .opacity(hideLabel ? 0 : 1)
        }
        .onHover { hovered = $0 }
        .accessibilityElement(children: .contain)
        .contextMenu {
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
