import Combine
import Foundation
import DialkitmacOSProtocol

public final class DialPanelState<Model: Codable & Equatable>: ObservableObject, Identifiable {
    public let id: UUID

    @Published public var name: String
    @DialPanelValues public var values: Model
    @Published public private(set) var presets: [DialPreset<Model>]
    @Published public private(set) var activePresetID: UUID?

    public private(set) var controls: [DialControl<Model>]

    @Published public private(set) var baseVersionName = "V1"
    private var versionThumbnails: [String: Data] = [:]
    private let persistenceKey: String?

    private var selectedSnapshot: Model?
    private var selectedThumbnail: Data?
    private var baseValues: Model
    /// The values your code declares, so Save changes writes only what differs.
    private var sourceDefaults: Model
    /// The initial value the code passed, to tell a real change apart from a repeat configure.
    private var codeInitial: Model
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
        onAction: ((String) -> Void)? = nil,
        sourceFile: String = #filePath,
        sourceLine: Int = #line
    ) {
        self.init(id: id, name: name, initial: initial, controls: controls, persistKey: persistKey,
                  onAction: onAction, sourceSite: (sourceFile, sourceLine))
    }
    #else
    public convenience init(
        id: UUID = UUID(),
        name: String,
        initial: Model,
        controls: [DialControl<Model>],
        persistKey: String? = nil,
        onAction: ((String) -> Void)? = nil,
        sourceFile: String = #fileID,
        sourceLine: Int = #line
    ) {
        self.init(id: id, name: name, initial: initial, controls: controls, persistKey: persistKey,
                  onAction: onAction, sourceSite: (sourceFile, sourceLine))
    }
    #endif

    private init(
        id: UUID,
        name: String,
        initial: Model,
        controls: [DialControl<Model>],
        persistKey: String?,
        onAction: ((String) -> Void)?,
        sourceSite: (file: String, line: Int)
    ) {
        self.id = id
        self.sourceFile = sourceSite.file
        self.sourceLine = sourceSite.line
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

        let fallbackSeed = dialCopyModel(initial ?? baseValues)
        var normalizedFallback = dialCopyModel(fallbackSeed)
        for control in controls {
            control.node.normalize(current: &normalizedFallback, fallback: fallbackSeed)
        }

        var nextValues = dialCopyModel(values)
        for control in controls {
            control.node.normalize(current: &nextValues, fallback: normalizedFallback)
        }

        var nextBase = dialCopyModel(baseValues)
        for control in controls {
            control.node.normalize(current: &nextBase, fallback: normalizedFallback)
        }

        var nextPresets = presets
        for index in nextPresets.indices {
            var candidate = dialCopyModel(nextPresets[index].values)
            for control in controls {
                control.node.normalize(current: &candidate, fallback: normalizedFallback)
            }
            nextPresets[index].values = candidate
        }

        self.controls = controls
        self.baseValues = nextBase
        // Re-running configure with the same code value (e.g. from onAppear) must not forget
        // values saved since launch; only a different initial value from code replaces them.
        if initial != nil, normalizedFallback != codeInitial {
            self.sourceDefaults = dialCopyModel(normalizedFallback)
            self.codeInitial = dialCopyModel(normalizedFallback)
        }
        self.presets = nextPresets
        if let name {
            self.name = name
        }
        applyInternalValueChange(nextValues)
        if var previous = selectedSnapshot {
            for control in controls { control.node.normalize(current: &previous, fallback: normalizedFallback) }
            selectedSnapshot = previous
        }
        persistVersions()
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
    }

    private func persistVersions() {
        guard let persistenceKey else { return }
        let archive = VersionsArchive(base: baseValues, presets: presets,
                                      activeID: activePresetID, baseName: baseVersionName,
                                      selectedSnapshot: hasEdits ? selectedSnapshot : nil)
        guard let data = try? JSONEncoder().encode(archive) else { return }
        UserDefaults.standard.set(data, forKey: persistenceKey)
    }

    private func persistThumbnails() {
        guard let persistenceKey else { return }
        UserDefaults.standard.set(versionThumbnails, forKey: persistenceKey + ".thumbnails")
    }

    private func restoreVersions() {
        guard let persistenceKey,
              let data = UserDefaults.standard.data(forKey: persistenceKey),
              let archive = try? JSONDecoder().decode(VersionsArchive.self, from: data),
              Set(archive.presets.map(\.id)).count == archive.presets.count else { return }
        func normalized(_ model: Model) -> Model {
            var value = dialCopyModel(model)
            for control in controls { control.node.normalize(current: &value, fallback: baseValues) }
            return value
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
        versionThumbnails = (UserDefaults.standard.dictionary(forKey: persistenceKey + ".thumbnails") as? [String: Data] ?? [:])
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

        return DialKitCopyInstruction.make(panelName: name, valuesJSON: json)
    }

    // MARK: - Save changes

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
        dialKitSourceEdits(values: values, defaults: sourceDefaults).map { edit in
            var edit = edit
            edit.presetID = activePresetID
            return edit
        }
    }

    /// Record what the inspector wrote: the values that were sent, not the current
    /// ones, which may have moved on while the save was in flight.
    package func markSourceSaved(_ edits: [DialKitSourceEdit]) {
        func applyingEdits(to model: Model) -> Model? {
            guard case var .object(fields)? = DialKitJSONValue(encoding: model) else { return nil }
            for edit in edits { fields[edit.key] = edit.new }
            return DialKitJSONValue.object(fields).decode(as: Model.self)
        }
        guard !edits.isEmpty, let merged = applyingEdits(to: sourceDefaults) else { return }
        sourceDefaults = merged
        // Switching already kept the outgoing edits. Only advance the current
        // version's baseline for fields actually written from this selection.
        if edits.allSatisfy({ $0.presetID == activePresetID }),
           let original = selectedSnapshot, let saved = applyingEdits(to: original), saved != original {
            selectedSnapshot = saved
            selectedThumbnail = nil
            setThumbnail(nil, for: activePresetID)
            persistVersions()
        }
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
        controls.flatMap { $0.node.resolve(state: self) }
    }

    package func triggerAction(path: String) {
        onAction?(path)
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
            control.node.normalizeMotion(current: &normalized, fallback: values)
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
