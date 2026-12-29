import Combine
import Foundation
import DialkitmacOSProtocol

// A stepped control can display 0.3 for a literal of 0.34. Only the literal
// is a safe comparison for source writes. Keep the normalized value for reset.
private struct SourceLiterals: Codable, Equatable {
    var declared: [[String]: DialKitJSONValue] = [:]
    var written: Set<[String]> = []

    init<Model: Encodable & Equatable>(_ initial: Model, normalized: Model) {
        guard initial != normalized,
              let raw = DialKitJSONValue(encoding: initial),
              let effective = DialKitJSONValue(encoding: normalized) else { return }
        func collect(_ raw: DialKitJSONValue, _ effective: DialKitJSONValue, path: [String]) {
            switch (raw, effective) {
            case (_, _) where raw.isNumber && effective.isNumber, (.string, .string):
                if raw != effective { declared[path] = raw }
            case let (.array(values), .array(defaults)):
                // The saver validates and acknowledges a range, vector or
                // CGPoint as a single property, including every coordinate.
                guard values != defaults, values.count == defaults.count,
                      (2...4).contains(values.count),
                      values.allSatisfy(\.isNumber) else { return }
                declared[path] = raw
            case let (.object(fields), .object(defaults)):
                for (key, value) in fields {
                    if let other = defaults[key] { collect(value, other, path: path + [key]) }
                }
            default: break
            }
        }
        collect(raw, effective, path: [])
    }

    func prepare(old: inout DialKitJSONValue, new: inout DialKitJSONValue, path: [String]) {
        // Leave unchanged siblings alone so saving one field cannot rewrite
        // another field just because its display value was rounded.
        guard !declared.isEmpty, old != new else { return }
        if let literal = declared[path], !written.contains(path) {
            guard case let .array(raw) = literal else { old = literal; return }
            guard case var .array(previous) = old, case var .array(next) = new,
                  raw.count == previous.count, raw.count == next.count else { return }
            // Validate the entire literal, but leave untouched coordinates at
            // their original precision on both sides of the source edit.
            for i in raw.indices where !written.contains(path + [String(i)]) {
                if previous[i] == next[i] { next[i] = raw[i] }
                previous[i] = raw[i]
            }
            old = .array(previous)
            new = .array(next)
            return
        }
        guard case var .object(fields) = old, case var .object(updates) = new else { return }
        for (key, var next) in updates {
            guard var previous = fields[key], previous != next else { continue }
            prepare(old: &previous, new: &next, path: path + [key])
            fields[key] = previous
            updates[key] = next
        }
        old = .object(fields)
        new = .object(updates)
    }

    mutating func acknowledge(_ edit: DialKitSourceEdit) -> DialKitSourceEdit {
        guard !declared.isEmpty else { return edit }
        var saved = edit
        saved.savedPaths = (edit.savedPaths ?? [[]]).flatMap { relative -> [[String]] in
            let path = [edit.key] + relative
            guard let literal = declared[path] else { return [relative] }
            guard case .array = literal else {
                written.insert(path)
                return [relative]
            }
            var old = edit.old, new = edit.new
            for key in relative {
                guard case let .object(fields) = old, case let .object(updates) = new,
                      let before = fields[key], let after = updates[key] else { return [] }
                old = before
                new = after
            }
            guard case let .array(before) = old, case let .array(after) = new,
                  before.count == after.count else { return [] }
            // Only merge coordinates that changed into the normalized model.
            return before.indices.filter { before[$0] != after[$0] }.map { i in
                written.insert(path + [String(i)])
                return relative + [String(i)]
            }
        }
        return saved
    }
}

public final class DialPanelState<Model: Codable & Equatable>: ObservableObject, Identifiable {
    public let id: UUID
    public let shortcuts: [String: String]
    public let shortcutOptions: [String: DialShortcut]
    @Published public private(set) var isOpen: Bool

    public func setOpen(_ open: Bool) {
        if isOpen != open { isOpen = open }
    }

    @Published public var name: String
    @DialPanelValues public var values: Model
    @Published public private(set) var presets: [DialPreset<Model>]
    @Published public private(set) var activePresetID: UUID?

    public private(set) var controls: [DialControl<Model>]

    @Published public private(set) var baseVersionName = "V1"
    private var versionThumbnails: [String: Data] = [:]
    private let persistenceKey: String?
    private let persistPresets: Bool
    private let storage: UserDefaults

    @Published package private(set) var pathCanvases: [String: DialPathTool] = [:]
    private var canvasOwners: [String: Set<UUID>] = [:]

    package func registerCanvas(_ owner: UUID, for path: String) {
        canvasOwners[path, default: []].insert(owner)
        if pathCanvases[path] == nil { pathCanvases[path] = .off }
    }

    package func unregisterCanvas(_ owner: UUID, for path: String) {
        canvasOwners[path]?.remove(owner)
        if canvasOwners[path]?.isEmpty == true {
            canvasOwners[path] = nil
            pathCanvases[path] = nil
        }
    }

    package func setPathTool(_ tool: DialPathTool, for path: String) {
        guard pathCanvases[path] != nil, tool == .off || !lockedPaths.contains(path) else { return }
        pathCanvases = pathCanvases.mapValues { _ in .off }
        pathCanvases[path] = tool
    }

    package func pathControl(_ path: String) -> (CGSize, DialBinding<String>)? {
        func find(_ controls: [DialResolvedControl]) -> (CGSize, DialBinding<String>)? {
            for control in controls {
                if control.path == path, case let .path(size, binding) = control.kind { return (size, binding) }
                if case let .group(group) = control.kind, let match = find(group.children) { return match }
            }
            return nil
        }
        return find(resolvedControls())
    }

    @Published public private(set) var lockedPaths = Set<String>()
    var editContext: DialEditContext<Model> {
        .init(defaults: sourceDefaults, baseline: selectedSnapshot ?? values)
    }
    private var selectedSnapshot: Model?
    private var selectedThumbnail: Data?
    private var baseValues: Model
    /// The values your code declares, so Save changes writes only what differs.
    private var sourceDefaults: Model
    /// The initial value the code passed, to tell a real change apart from a repeat configure.
    private var codeInitial: Model
    private var sourceLiterals: SourceLiterals
    private var reversedRanges: Set<WritableKeyPath<Model, [Double]>>
    /// Where this panel was created in your code (`#filePath` and `#line`), recorded
    /// automatically so the inspector's Save changes knows which file to update.
    public let sourceFile: String
    public let sourceLine: Int
    private var isApplyingInternalChange = false
    private let onAction: ((String) -> Void)?
    package let panelBox: AnyDialPanelBox

    // Save changes needs the absolute path of the file that creates the panel. Debug builds
    // record it with #filePath; release builds use #fileID so no path from the developer's
    // Mac is compiled into a shipped app.
    #if DEBUG
    public convenience init(
        id: UUID = UUID(),
        name: String,
        initial: Model,
        controls: [DialControl<Model>],
        persistKey: String? = nil,
        persistPresets: Bool = true,
        storage: UserDefaults = .standard,
        shortcuts: [String: String] = [:],
        shortcutOptions: [String: DialShortcut] = [:],
        defaultCollapsed: Bool = false,
        onAction: ((String) -> Void)? = nil,
        sourceFile: String = #filePath,
        sourceLine: Int = #line
    ) {
        self.init(id: id, name: name, initial: initial, controls: controls, persistKey: persistKey,
                  persistPresets: persistPresets, storage: storage,
                  shortcuts: shortcuts, shortcutOptions: shortcutOptions, defaultCollapsed: defaultCollapsed,
                  onAction: onAction, sourceSite: (sourceFile, sourceLine))
    }
    #else
    public convenience init(
        id: UUID = UUID(),
        name: String,
        initial: Model,
        controls: [DialControl<Model>],
        persistKey: String? = nil,
        persistPresets: Bool = true,
        storage: UserDefaults = .standard,
        shortcuts: [String: String] = [:],
        shortcutOptions: [String: DialShortcut] = [:],
        defaultCollapsed: Bool = false,
        onAction: ((String) -> Void)? = nil,
        sourceFile: String = #fileID,
        sourceLine: Int = #line
    ) {
        self.init(id: id, name: name, initial: initial, controls: controls, persistKey: persistKey,
                  persistPresets: persistPresets, storage: storage,
                  shortcuts: shortcuts, shortcutOptions: shortcutOptions, defaultCollapsed: defaultCollapsed,
                  onAction: onAction, sourceSite: (sourceFile, sourceLine))
    }
    #endif

    private init(
        id: UUID,
        name: String,
        initial: Model,
        controls: [DialControl<Model>],
        persistKey: String?,
        persistPresets: Bool,
        storage: UserDefaults,
        shortcuts: [String: String],
        shortcutOptions: [String: DialShortcut],
        defaultCollapsed: Bool,
        onAction: ((String) -> Void)?,
        sourceSite: (file: String, line: Int)
    ) {
        self.id = id
        self.shortcuts = shortcuts
        self.shortcutOptions = shortcutOptions
        self.isOpen = !defaultCollapsed
        self.sourceFile = sourceSite.file
        self.sourceLine = sourceSite.line
        self.persistPresets = persistPresets
        self.storage = storage
        self.persistenceKey = persistKey.map { "dialkit.versions.\($0)" }
        self.name = name
        self.controls = controls
        var normalizedInitial = dialCopyModel(initial)
        for control in controls {
            control.node.normalize(current: &normalizedInitial, fallback: initial)
        }
        self._values = DialPanelValues(wrappedValue: normalizedInitial)
        self.baseValues = dialCopyModel(normalizedInitial)
        self.sourceDefaults = dialCopyModel(normalizedInitial)
        self.codeInitial = dialCopyModel(normalizedInitial)
        self.sourceLiterals = SourceLiterals(initial, normalized: normalizedInitial)
        self.reversedRanges = Self.reversedRangeKeys(initial, controls: controls)
        self.presets = []
        self.activePresetID = nil
        self.onAction = onAction
        self.panelBox = AnyDialPanelBox(id: id)
        self._values.bind(to: self)
        restoreVersions()
        if selectedSnapshot == nil { rememberSelection() }
        self.panelBox.bind(to: self)
        DialStore.shared.register(panelBox)
    }

    deinit {
        _values.cancelBindings()
        DialStore.shared.unregister(panelBox)
    }

    /// Make this instance the edit target for its ID when its view appears.
    /// Use a stable ID for a logical panel that Xcode may recreate while
    /// retaining older view instances. Call on the UI thread.
    public func activate() {
        DialStore.shared.register(panelBox)
    }

    /// Remove this instance when its view disappears. A newer instance with
    /// the same ID remains registered. Call on the UI thread.
    public func deactivate() {
        DialStore.shared.unregister(panelBox)
    }

    public func configure(
        name: String? = nil,
        initial: Model? = nil,
        controls: [DialControl<Model>]
    ) {
        objectWillChange.send()

        // Inferred bounds come from the declared or saved defaults. The base
        // version is editable and must never set the bounds for other versions.
        var defaults = sourceDefaults
        var oldDefaults: Model?
        if let initial {
            var normalized = dialCopyModel(initial)
            for (_, field) in controls.flatMap({ $0.node.fields() }) {
                // Invalid replacement motion configs retain the last valid definition.
                field.normalize(&normalized, field.validateAssignment ? codeInitial : initial)
            }
            // A repeat configure (e.g. onAppear) must preserve saves since launch.
            let literals = SourceLiterals(initial, normalized: normalized)
            reversedRanges = Self.reversedRangeKeys(initial, controls: controls)
            if normalized != codeInitial || literals.declared != sourceLiterals.declared {
                sourceLiterals = literals
                oldDefaults = sourceDefaults
                defaults = normalized
            }
        }

        func updated(_ model: Model) -> Model {
            reconciled(model, previous: oldDefaults, defaults: defaults, controls: controls)
        }
        let nextValues = updated(values)
        let nextBase = updated(baseValues)
        var nextPresets = presets
        for index in nextPresets.indices {
            nextPresets[index].values = updated(nextPresets[index].values)
        }
        selectedSnapshot = selectedSnapshot.map(updated)

        self.controls = controls
        self.baseValues = nextBase
        if oldDefaults != nil {
            self.sourceDefaults = dialCopyModel(defaults)
            self.codeInitial = dialCopyModel(defaults)
        }
        self.presets = nextPresets
        if let name {
            self.name = name
        }
        applyInternalValueChange(nextValues)
        persistVersions()
    }

    // Compare the original values before clamping. A tighter range can make
    // a tuned value look like the old default.
    private func reconciled(_ model: Model, previous: Model?, defaults: Model,
                            controls: [DialControl<Model>]) -> Model {
        var result = dialCopyModel(model)
        for (_, field) in controls.flatMap({ $0.node.fields() }) {
            if let previous, field.matches(previous)(model) {
                field.reset(&result, defaults, [])
            }
            field.normalize(&result, defaults)
        }
        if let clips = model as? [String: DialClip], let prior = previous as? [String: DialClip],
           let fresh = defaults as? [String: DialClip] {
            var merged = fresh
            for (key, clip) in clips where fresh[key] != nil && prior[key] != clip {
                merged[key] = clip
            }
            return merged as? Model ?? result
        }
        return result
    }

    public var hasEdits: Bool { selectedSnapshot.map { $0 != values } ?? false }

    public func keepEdits() {
        rememberSelection()
        persistVersions()
    }

    private func rememberSelection() {
        selectedSnapshot = dialCopyModel(values)
        selectedThumbnail = thumbnail(for: activePresetID)
    }

    /// Fork the current draft, leaving the version we started on intact.
    @discardableResult public func newVersion(named name: String = "") -> Bool {
        let preview = thumbnail(for: activePresetID)
        newVersion(named: name, thumbnail: hasEdits && preview == selectedThumbnail ? nil : preview)
        return true
    }

    func newVersion(named name: String, thumbnail: Data?) {
        // Restore the outgoing version before publishing or persisting the new one.
        // A capture of the draft only belongs to the incoming version.
        if hasEdits, let previous = selectedSnapshot {
            if let id = activePresetID, let index = presets.firstIndex(where: { $0.id == id }) {
                presets[index].values = previous
            } else {
                baseValues = previous
            }
            setThumbnail(selectedThumbnail, for: activePresetID)
        } else if self.thumbnail(for: activePresetID) == nil, let thumbnail {
            setThumbnail(thumbnail, for: activePresetID)
        }
        savePreset(named: name)
        setThumbnail(thumbnail, for: activePresetID)
    }

    public func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? nextPresetName : uniqueName(trimmed)
        let preset = DialPreset(name: resolvedName, values: dialCopyModel(values))
        presets.append(preset)
        activePresetID = preset.id
        keepEdits()
    }

    public func loadPreset(id: UUID) {
        guard activePresetID != id, let preset = presets.first(where: { $0.id == id }) else { return }
        activePresetID = id
        applyInternalValueChange(dialCopyModel(preset.values))
        keepEdits()
    }

    public func clearActivePreset() {
        guard activePresetID != nil else { return }
        activePresetID = nil
        applyInternalValueChange(dialCopyModel(baseValues))
        keepEdits()
    }

    public func deletePreset(id: UUID) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        presets.remove(at: index)
        versionThumbnails[id.uuidString] = nil
        persistThumbnails()
        if activePresetID != id {
            persistVersions()
        } else if index > 0 {
            loadPreset(id: presets[index - 1].id)
        } else {
            clearActivePreset()
        }
    }

    /// Rename a saved version, or the editable base when id is nil.
    public func renameVersion(id: UUID?, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let id {
            guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
            presets[index].name = uniqueName(name, excluding: id)
        } else {
            baseVersionName = uniqueName(name, includeBase: false)
        }
        persistVersions()
    }

    private func uniqueName(_ proposed: String, excluding: UUID? = nil, includeBase: Bool = true) -> String {
        var names = Set(presets.filter { $0.id != excluding }.map(\.name))
        if includeBase { names.insert(baseVersionName) }
        var result = proposed, suffix = 2
        while names.contains(result) {
            result = "\(proposed) \(suffix)"
            suffix += 1
        }
        return result
    }

    package func thumbnail(for id: UUID?) -> Data? {
        versionThumbnails[id?.uuidString ?? "base"]
    }

    package func setThumbnail(_ data: Data?, for id: UUID?) {
        guard id == nil || presets.contains(where: { $0.id == id }),
              data == nil || data!.count <= 256 * 1024 else { return }
        if id == activePresetID && !hasEdits { selectedThumbnail = data }
        versionThumbnails[id?.uuidString ?? "base"] = data
        persistThumbnails()
    }

    private struct VersionsArchive: Codable {
        var base: Model
        var presets: [DialPreset<Model>]
        var activeID: UUID?
        var baseName: String
        // Older archives only stored the live values. Preserve the pre-edit
        // values as well so a draft can still be forked after relaunch.
        var selectedSnapshot: Model?
        var defaults: Model?
        // A save may precede recompilation. Preserve both baselines until
        // the build catches up, even if the old binary is launched again.
        var savedDefaults: Model?
        var sourceLiterals: SourceLiterals?
        // Archives from the previous release recorded only scalar numbers.
        var sourceNumbers: SourceLiterals?
    }

    private func persistVersions() {
        guard let persistenceKey else { return }
        let archive = VersionsArchive(
            base: persistPresets ? baseValues : values,
            presets: persistPresets ? presets : [],
            activeID: persistPresets ? activePresetID : nil,
            baseName: persistPresets ? baseVersionName : "V1",
            selectedSnapshot: persistPresets && hasEdits ? selectedSnapshot : nil,
            defaults: codeInitial,
            savedDefaults: sourceDefaults == codeInitial ? nil : sourceDefaults,
            sourceLiterals: sourceLiterals
        )
        guard let data = try? JSONEncoder().encode(archive) else { return }
        storage.set(data, forKey: persistenceKey)
    }

    private func persistThumbnails() {
        guard persistPresets, let persistenceKey else { return }
        storage.set(versionThumbnails, forKey: persistenceKey + ".thumbnails")
    }

    private func restoreVersions() {
        guard let persistenceKey,
              let data = storage.data(forKey: persistenceKey),
              let archive = try? JSONDecoder().decode(VersionsArchive.self, from: data),
              Set(archive.presets.map(\.id)).count == archive.presets.count else { return }
        let archived = archive.sourceLiterals ?? archive.sourceNumbers
        let comparable = archive.sourceLiterals != nil ? sourceLiterals.declared : sourceLiterals.declared.filter {
            if case .number = $0.value { return true }
            return false
        }
        let sameBuild = archive.defaults == codeInitial && (archived?.declared ?? [:]) == comparable
        if sameBuild, let archived { sourceLiterals.written = archived.written }
        if sameBuild, let saved = archive.savedDefaults {
            sourceDefaults = dialCopyModel(saved)
        }
        let previous = sameBuild ? nil : (archive.savedDefaults ?? archive.defaults)
        func normalized(_ model: Model) -> Model {
            reconciled(model, previous: previous, defaults: sourceDefaults, controls: controls)
        }
        if !persistPresets {
            let current = archive.activeID.flatMap { id in archive.presets.first { $0.id == id }?.values }
            baseValues = normalized(current ?? archive.base)
            applyInternalValueChange(dialCopyModel(baseValues))
            return
        }
        let restoredBase = normalized(archive.base)
        let restoredPresets = archive.presets.map {
            DialPreset(id: $0.id, name: $0.name, values: normalized($0.values))
        }
        baseValues = restoredBase
        presets = restoredPresets
        baseVersionName = archive.baseName.isEmpty ? "V1" : archive.baseName
        activePresetID = presets.contains(where: { $0.id == archive.activeID }) ? archive.activeID : nil
        applyInternalValueChange(activePresetID.flatMap { id in presets.first { $0.id == id }?.values } ?? baseValues)
        let keys = Set(presets.map { $0.id.uuidString } + ["base"])
        versionThumbnails = (storage.dictionary(forKey: persistenceKey + ".thumbnails") as? [String: Data] ?? [:])
            .filter { keys.contains($0.key) && $0.value.count <= 256 * 1024 }
        if archive.activeID == activePresetID, let original = archive.selectedSnapshot {
            selectedSnapshot = normalized(original)
            selectedThumbnail = thumbnail(for: activePresetID)
        }
    }

    public func copyInstructionText() -> String {
        copyInstructionText(keys: nil)
    }

    /// The copy text, limited to the given top-level keys when `keys` is set,
    /// such as the values Save changes couldn't write.
    package func copyInstructionText(keys: Set<String>?) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let data: Data?
        if let keys, case let .object(fields)? = DialKitJSONValue(encoding: values) {
            data = try? encoder.encode(DialKitJSONValue.object(fields.filter { keys.contains($0.key) }))
        } else {
            data = try? encoder.encode(values)
        }
        guard let data, let json = String(data: data, encoding: .utf8) else {
            return ""
        }

        return DialKitCopyInstruction.make(panelName: name, valuesJSON: json, timeline: panelBox.timelineProvider != nil)
    }

    // MARK: - Save changes

    private static func reversedRangeKeys(_ initial: Model, controls: [DialControl<Model>])
        -> Set<WritableKeyPath<Model, [Double]>> {
        Set(controls.flatMap { $0.node.fields() }.compactMap { _, field in
            guard let key = field.rangeKey else { return nil }
            let pair = initial[keyPath: key]
            return pair.count == 2 && pair[0] > pair[1] ? key : nil
        })
    }

    // A range sorts its handles for editing. Keep source comparisons, literal
    // precision and acknowledgements in declaration order, even for nested keys.
    private func swappingReversedRanges(_ model: Model) -> Model {
        guard !reversedRanges.isEmpty else { return model }
        var copy = dialCopyModel(model)
        for key in reversedRanges where copy[keyPath: key].count == 2 {
            copy[keyPath: key].swapAt(0, 1)
        }
        return copy
    }

    /// Where the panel was declared, for Save changes. Nil unless the file is an
    /// absolute path, which only debug builds record.
    package var sourceSite: DialKitSourceSite? {
        guard sourceFile.hasPrefix("/") else { return nil }
        return DialKitSourceSite(file: sourceFile, line: sourceLine, modelType: String(reflecting: Model.self))
    }

    /// Whether any value differs from your code. Cheap enough to check on every
    /// snapshot; `sourceEdits()` encodes the model and runs only on Save.
    package var hasSourceChanges: Bool {
        values != sourceDefaults
    }

    /// Top-level properties whose current values differ from your code.
    package func sourceEdits() -> [DialKitSourceEdit] {
        dialKitSourceEdits(values: swappingReversedRanges(values), defaults: swappingReversedRanges(sourceDefaults)).map { edit in
            var edit = edit
            sourceLiterals.prepare(old: &edit.old, new: &edit.new, path: [edit.key])
            edit.presetID = activePresetID
            return edit
        }
    }

    /// Record what the inspector wrote: the values that were sent, not the current
    /// ones, which may have moved on while the save was in flight.
    package func markSourceSaved(_ edits: [DialKitSourceEdit]) {
        guard !edits.isEmpty else { return }
        var literals = sourceLiterals
        let edits = edits.map { literals.acknowledge($0) }
        func applyingEdits(to model: Model) -> Model? {
            guard case var .object(fields)? = DialKitJSONValue(encoding: swappingReversedRanges(model)) else { return nil }
            for edit in edits {
                fields[edit.key] = edit.applying(to: fields[edit.key] ?? .null)
            }
            return DialKitJSONValue.object(fields).decode(as: Model.self).map(swappingReversedRanges)
        }
        guard let merged = applyingEdits(to: sourceDefaults) else { return }
        sourceDefaults = merged
        sourceLiterals = literals
        // Switching already kept the outgoing edits. Only advance the current
        // version's baseline for fields actually written from this selection.
        if edits.allSatisfy({ $0.presetID == activePresetID }),
           let original = selectedSnapshot, let saved = applyingEdits(to: original), saved != original {
            selectedSnapshot = saved
            selectedThumbnail = nil
            setThumbnail(nil, for: activePresetID)
        }
        persistVersions()
        objectWillChange.send()
    }

    package var nextPresetName: String {
        var highest = 1
        for name in presets.map(\.name) + [baseVersionName] {
            let prefix = name.hasPrefix("Version ") ? "Version " : "V"
            guard name.hasPrefix(prefix) else { continue }
            let digits = name.dropFirst(prefix.count)
            if digits.allSatisfy(\.isNumber), let number = Int(digits), number < Int.max {
                highest = max(highest, number)
            }
        }
        return "V\(highest + 1)"
    }

    package var presetSummaries: [DialPresetSummary] {
        presets.map { DialPresetSummary(id: $0.id, name: $0.name) }
    }

    package func resolvedControls() -> [DialResolvedControl] {
        controls.map { $0.node.resolve(state: self) }
    }

    package func triggerAction(path: String) {
        onAction?(path)
    }

    func edit(path: String, _ change: (inout Model) -> Bool) {
        guard !lockedPaths.contains(path) else { return }
        var updated = dialCopyModel(values)
        guard change(&updated) else { return }
        // Apply component locks to complete motion writes too (mode changes,
        // pasted Béziers and two-coordinate handle drags).
        let locks = componentLocks(for: path)
        if !locks.isEmpty, let field = fields.first(where: { $0.0 == path })?.1 {
            var protected = dialCopyModel(values)
            field.reset(&protected, updated, locks)
            updated = protected
        }
        if updated != values { values = updated }
    }

    private func componentLocks(for path: String) -> Set<String> {
        Set(lockedPaths.filter { $0.hasPrefix(path + ".") }.map { String($0.dropFirst(path.count + 1)) })
    }

    private var fields: [(String, DialField<Model>)] { controls.flatMap { $0.node.fields() } }

    public func setLocked(_ locked: Bool, for path: String) {
        if locked, pathCanvases[path] != nil { pathCanvases[path] = .off }
        if locked { lockedPaths.insert(path) } else { lockedPaths.remove(path) }
    }

    /// Controller writes deliberately bypass gesture locks.
    public func setValue<Value>(_ path: String, _ value: Value) { setValues([path: value]) }

    public func setValues(_ changes: [String: Any]) {
        var updated = dialCopyModel(values)
        var changed = false
        func flattened(_ input: [String: Any], prefix: String) -> [String: Any] {
            var result = [String: Any]()
            for (key, value) in input {
                let path = dialResolvedPath(prefix: prefix, path: key)
                if let nested = value as? [String: Any] {
                    result.merge(flattened(nested, prefix: path)) { _, last in last }
                } else { result[path] = value }
            }
            return result
        }
        let input = flattened(changes, prefix: "")
        for (path, field) in fields {
            if let raw = input[path], field.assign(&updated, raw, editContext) { changed = true }
        }
        if changed {
            values = updated
        }
    }

    public func randomize(in folder: String? = nil) { batch(folder, random: true) }
    public func reset(in folder: String? = nil) {
        // Timelines store clips directly without control fields. Reset the active version in place.
        if folder == nil, panelBox.timelineProvider != nil {
            values = resetDefaults
        } else {
            batch(folder, random: false)
        }
    }

    private func unlockedFields(in folder: String?) -> [(String, DialField<Model>)] {
        fields.filter { path, _ in
            !lockedPaths.contains(path) && (folder.map { path == $0 || path.hasPrefix($0 + ".") } ?? true)
        }
    }

    // Controls may have changed since the defaults were declared or saved.
    // Keep the original values for source comparisons and future wider ranges.
    private var resetDefaults: Model {
        var defaults = dialCopyModel(sourceDefaults)
        for control in controls {
            control.node.normalize(current: &defaults, fallback: sourceDefaults)
        }
        return defaults
    }

    package func canReset(in folder: String?) -> Bool {
        let defaults = resetDefaults
        return unlockedFields(in: folder).contains { _, field in !field.matches(defaults)(values) }
    }

    private func batch(_ folder: String?, random: Bool) {
        let targets = unlockedFields(in: folder)
        let defaults = random ? sourceDefaults : resetDefaults
        var model = dialCopyModel(values)
        for (path, field) in targets {
            if random { field.randomize?(&model, defaults) }
            else {
                field.reset(&model, defaults, componentLocks(for: path))
            }
        }
        if model != values { values = model }
    }

    public func resetValues() {
        activePresetID = nil
        values = resetDefaults
        keepEdits()
    }

    private func synchronizeValues() {
        if let activePresetID, let index = presets.firstIndex(where: { $0.id == activePresetID }) {
            presets[index].values = dialCopyModel(values)
        } else {
            baseValues = dialCopyModel(values)
        }
    }

    fileprivate func normalizedValues(_ newValue: Model) -> Model {
        var normalized = dialCopyModel(newValue)
        for control in controls {
            control.node.normalize(current: &normalized, fallback: values, assignment: true)
        }
        return normalized
    }

    fileprivate func valuesDidChange() {
        guard !isApplyingInternalChange else { return }
        synchronizeValues()
        persistVersions()
    }

    private func applyInternalValueChange(_ newValue: Model) {
        isApplyingInternalChange = true
        values = newValue
        isApplyingInternalChange = false
    }
}

/// Publishes validated panel values and supports lifetime-managed Combine
/// assignment through `publisher.assign(to: &panel.$values)`.
@propertyWrapper
public struct DialPanelValues<Model: Codable & Equatable> {
    fileprivate final class Storage {
        @Published var value: Model
        weak var state: DialPanelState<Model>?
        var bindings: Set<AnyCancellable> = []

        init(_ value: Model) { self.value = value }
    }

    private let storage: Storage

    public init(wrappedValue: Model) {
        self.storage = Storage(wrappedValue)
    }

    @available(*, unavailable, message: "DialPanelValues is managed by DialPanelState.")
    public var wrappedValue: Model {
        get { fatalError() }
        set { fatalError() }
    }

    /// The writable projection lets Combine assignment retain a subscription
    /// in this panel. Assignments use the validated values setter, never the
    /// underlying Published storage directly.
    public var projectedValue: Publisher {
        get { Publisher(storage: storage) }
        nonmutating set {
            // assign(to:) installs its subscription in the existing storage.
            // Swift's inout writeback must not replace this panel's identity.
        }
    }

    fileprivate func bind(to state: DialPanelState<Model>) { storage.state = state }
    fileprivate func cancelBindings() { storage.bindings.removeAll() }

    public struct Publisher: Combine.Publisher {
        public typealias Output = Model
        public typealias Failure = Never
        fileprivate let storage: Storage

        public func receive<S: Subscriber>(subscriber: S) where S.Input == Model, S.Failure == Never {
            storage.$value.receive(subscriber: subscriber)
        }

        fileprivate func assign<P: Combine.Publisher>(from publisher: P) where P.Output == Model, P.Failure == Never {
            publisher.sink { [weak storage] value in
                storage?.state?.values = value
            }.store(in: &storage.bindings)
        }
    }

    public static subscript(
        _enclosingInstance state: DialPanelState<Model>,
        wrapped wrappedKeyPath: ReferenceWritableKeyPath<DialPanelState<Model>, Model>,
        storage storageKeyPath: ReferenceWritableKeyPath<DialPanelState<Model>, Self>
    ) -> Model {
        get { state[keyPath: storageKeyPath].storage.value }
        set {
            let normalized = state.normalizedValues(newValue)
            state.objectWillChange.send()
            state[keyPath: storageKeyPath].storage.value = normalized
            state.valuesDidChange()
        }
    }
}

public extension Combine.Publisher where Failure == Never, Output: Codable & Equatable {
    /// Assigns each value through panel validation and cancels automatically
    /// when the panel is released, matching Combine's Published assignment use.
    func assign(to published: inout DialPanelValues<Output>.Publisher) {
        published.assign(from: self)
    }
}
