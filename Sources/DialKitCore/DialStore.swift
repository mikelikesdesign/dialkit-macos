import Combine
import Foundation
import DialkitmacOSProtocol

public typealias DialShortcut = DialkitmacOSProtocol.DialShortcut

package final class AnyDialPanelBox: ObservableObject, Identifiable {
    package let id: UUID
    package let objectWillChange = ObservableObjectPublisher()

    private var accordionExpandedStates: [String: Bool] = [:]
    private var nameProvider: (() -> String)?
    private var controlsProvider: (() -> [DialResolvedControl])?
    private var presetsProvider: (() -> [DialPresetSummary])?
    private var activePresetProvider: (() -> UUID?)?
    private var nextPresetNameProvider: (() -> String)?
    package var newVersion: (String, Data?) -> Void = { _, _ in }
    package var hasEdits: () -> Bool = { false }
    package var keepEdits: () -> Void = {}
    private var loadPresetHandler: ((UUID) -> Void)?
    private var clearPresetHandler: (() -> Void)?
    private var deletePresetHandler: ((UUID) -> Void)?
    private var baseNameProvider: (() -> String)?
    private var renameVersionHandler: ((UUID?, String) -> Void)?
    private var thumbnailProvider: ((UUID?) -> Data?)?
    private var thumbnailHandler: ((Data?, UUID?) -> Void)?
    private var copyTextProvider: (() -> String)?
    private var keyedCopyTextProvider: ((Set<String>) -> String)?
    private var sourceSiteProvider: (() -> DialKitSourceSite?)?
    private var hasSourceChangesProvider: (() -> Bool)?
    private var sourceEditsProvider: (() -> [DialKitSourceEdit])?
    private var markSourceSavedHandler: (([DialKitSourceEdit]) -> Void)?
    private var cancellable: AnyCancellable?
    package var timelineProvider: (() -> DialKitTimelineSnapshot?)?
    package var timelineCommand: ((DialKitPanelCommand) -> Void)?
    var panelCommand: ((DialKitPanelCommand) -> Void)?
    var currentUploads: [String: (url: String, id: String)] = [:]
    var shortcuts = [String: String]()
    var shortcutOptions = [String: DialShortcut]()
    var openState: () -> Bool = { true }
    var canvases: () -> [String: DialPathTool] = { [:] }
    var locks: () -> Set<String> = { [] }

    package init(id: UUID) {
        self.id = id
    }

    package var baseVersionName: String { baseNameProvider?() ?? "V1" }
    package func renameVersion(id: UUID?, name: String) { renameVersionHandler?(id, name) }
    package func thumbnail(for id: UUID?) -> Data? { thumbnailProvider?(id) }
    package func setThumbnail(_ data: Data?, for id: UUID?) { thumbnailHandler?(data, id) }

    package var name: String { nameProvider?() ?? "" }
    package var controls: [DialResolvedControl] { controlsProvider?() ?? [] }
    package var presets: [DialPresetSummary] { presetsProvider?() ?? [] }
    package var activePresetID: UUID? { activePresetProvider?() }
    package var nextPresetName: String { nextPresetNameProvider?() ?? "V2" }
    package var copyInstructionText: String { copyTextProvider?() ?? "" }
    package func copyInstructionText(keys: Set<String>) -> String { keyedCopyTextProvider?(keys) ?? "" }
    package var sourceSite: DialKitSourceSite? { sourceSiteProvider?() }
    package var hasSourceChanges: Bool { hasSourceChangesProvider?() ?? false }
    package var sourceEdits: [DialKitSourceEdit] { sourceEditsProvider?() ?? [] }
    package func markSourceSaved(_ edits: [DialKitSourceEdit]) { markSourceSavedHandler?(edits) }

    package func accordionExpanded(for id: String, default defaultValue: Bool) -> Bool {
        if let stored = accordionExpandedStates[id] {
            return stored
        }

        accordionExpandedStates[id] = defaultValue
        return defaultValue
    }

    package func setAccordionExpanded(_ isExpanded: Bool, for id: String) {
        guard accordionExpandedStates[id] != isExpanded else {
            return
        }

        accordionExpandedStates[id] = isExpanded
        objectWillChange.send()
    }

    package func pruneAccordionExpanded(validIDs: Set<String>) {
        accordionExpandedStates = accordionExpandedStates.filter { validIDs.contains($0.key) }
    }

    package func loadPreset(id: UUID) {
        loadPresetHandler?(id)
    }

    package func clearActivePreset() {
        clearPresetHandler?()
    }

    package func deletePreset(id: UUID) {
        deletePresetHandler?(id)
    }

    package func bind<Model>(to state: DialPanelState<Model>) where Model: Codable & Equatable {
        shortcuts = state.shortcuts
        shortcutOptions = state.shortcutOptions
        openState = { [weak state] in state?.isOpen ?? true }
        canvases = { [weak state] in state?.pathCanvases ?? [:] }
        locks = { [weak state] in state?.lockedPaths ?? [] }
        panelCommand = { [weak state] command in
            switch command {
            case let .setOpen(open): state?.setOpen(open)
            case let .pathTool(path, tool): state?.setPathTool(tool, for: path)
            case let .lock(path, locked): state?.setLocked(locked, for: path)
            case let .reset(folder): state?.reset(in: folder)
            case let .randomize(folder): state?.randomize(in: folder)
            case .cycleSpeed: DialPlayback.shared.cycle()
            default: state?.panelBox.timelineCommand?(command)
            }
        }
        baseNameProvider = { [weak state] in state?.baseVersionName ?? "V1" }
        renameVersionHandler = { [weak state] id, name in state?.renameVersion(id: id, name: name) }
        thumbnailProvider = { [weak state] id in state?.thumbnail(for: id) }
        thumbnailHandler = { [weak state] data, id in state?.setThumbnail(data, for: id) }
        nameProvider = { [weak state] in state?.name ?? "" }
        controlsProvider = { [weak state] in state?.resolvedControls() ?? [] }
        presetsProvider = { [weak state] in state?.presetSummaries ?? [] }
        activePresetProvider = { [weak state] in state?.activePresetID }
        nextPresetNameProvider = { [weak state] in state?.nextPresetName ?? "V2" }
        newVersion = { [weak state] name, thumbnail in state?.newVersion(named: name, thumbnail: thumbnail) }
        hasEdits = { [weak state] in state?.hasEdits ?? false }
        keepEdits = { [weak state] in state?.keepEdits() }
        loadPresetHandler = { [weak state] id in state?.loadPreset(id: id) }
        clearPresetHandler = { [weak state] in state?.clearActivePreset() }
        deletePresetHandler = { [weak state] id in state?.deletePreset(id: id) }
        copyTextProvider = { [weak state] in state?.copyInstructionText() ?? "" }
        keyedCopyTextProvider = { [weak state] keys in state?.copyInstructionText(keys: keys) ?? "" }
        sourceSiteProvider = { [weak state] in state?.sourceSite }
        hasSourceChangesProvider = { [weak state] in state?.hasSourceChanges ?? false }
        sourceEditsProvider = { [weak state] in state?.sourceEdits() ?? [] }
        markSourceSavedHandler = { [weak state] edits in state?.markSourceSaved(edits) }
        cancellable = state.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

public final class DialStore: ObservableObject {
    public static let shared = DialStore()

    @Published package private(set) var panels: [AnyDialPanelBox] = []
    private var panelCancellables: [UUID: AnyCancellable] = [:]

    private init() {}

    package func register(_ panel: AnyDialPanelBox) {
        if let index = panels.firstIndex(where: { $0.id == panel.id }) {
            panels[index] = panel
        } else {
            panels.append(panel)
        }

        panelCancellables[panel.id] = panel.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    package func unregister(_ panel: AnyDialPanelBox) {
        // A newer state may already have registered the same stable ID.
        guard let index = panels.firstIndex(where: { $0 === panel }) else { return }
        panels.remove(at: index)
        panelCancellables[panel.id] = nil
    }

    package func resetForTesting() {
        panels.removeAll()
        panelCancellables.removeAll()
    }
}

public extension DialStore {
    func getPanelOpen(_ id: UUID) -> Bool? {
        panels.first { $0.id == id }?.openState()
    }

    func setPanelOpen(_ id: UUID, _ open: Bool) {
        panels.first { $0.id == id }?.perform(.setOpen(open))
    }

    func togglePanelOpen(_ id: UUID) {
        if let open = getPanelOpen(id) { setPanelOpen(id, !open) }
    }

    @discardableResult
    func setRemoteMotionComponent(panelID: UUID, path: String, component: DialKitMotionComponent) -> Bool {
        guard let panel = panels.first(where: { $0.id == panelID }) else { return false }
        return panel.setRemoteMotionComponent(path: path, component: component)
    }

    func remoteSnapshot(appName: String) -> DialKitSessionSnapshot {
        DialKitSessionSnapshot(
            appName: appName,
            panels: panels.map { $0.remoteSnapshot }
        )
    }

    @discardableResult
    func setRemoteControlValue(panelID: UUID, path: String, value: DialKitControlValue) -> Bool {
        guard let panel = panels.first(where: { $0.id == panelID }) else {
            return false
        }

        return panel.setRemoteControlValue(path: path, value: value)
    }

    @discardableResult
    func triggerRemoteAction(panelID: UUID, path: String) -> Bool {
        guard let panel = panels.first(where: { $0.id == panelID }) else {
            return false
        }

        return panel.triggerRemoteAction(path: path)
    }

    @discardableResult
    func saveRemotePreset(panelID: UUID, name: String) -> Bool {
        guard let panel = panels.first(where: { $0.id == panelID }) else {
            return false
        }

        panel.newVersion(name, nil)
        return true
    }

    @discardableResult
    func loadRemotePreset(panelID: UUID, presetID: UUID) -> Bool {
        guard let panel = panels.first(where: { $0.id == panelID }) else {
            return false
        }

        panel.loadPreset(id: presetID)
        return true
    }

    @discardableResult
    func clearRemoteActivePreset(panelID: UUID) -> Bool {
        guard let panel = panels.first(where: { $0.id == panelID }) else {
            return false
        }

        panel.clearActivePreset()
        return true
    }

    @discardableResult
    func deleteRemotePreset(panelID: UUID, presetID: UUID) -> Bool {
        guard let panel = panels.first(where: { $0.id == panelID }) else {
            return false
        }

        panel.deletePreset(id: presetID)
        return true
    }
}
