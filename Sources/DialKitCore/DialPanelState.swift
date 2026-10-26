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

    private var baseValues: Model
    private var isApplyingInternalChange = false
    private let onAction: ((String) -> Void)?
    package let panelBox: AnyDialPanelBox

    public init(
        id: UUID = UUID(),
        name: String,
        initial: Model,
        controls: [DialControl<Model>],
        persistKey: String? = nil,
        onAction: ((String) -> Void)? = nil
    ) {
        self.id = id
        self.persistenceKey = persistKey.map { "dialkit.versions.\($0)" }
        self.name = name
        self.controls = controls
        var normalizedInitial = dialCopyModel(initial)
        for control in controls {
            control.node.normalize(current: &normalizedInitial, fallback: initial)
        }
        self._values = DialPanelValues(wrappedValue: normalizedInitial)
        self.baseValues = dialCopyModel(normalizedInitial)
        self.presets = []
        self.activePresetID = nil
        self.onAction = onAction
        self.panelBox = AnyDialPanelBox(id: id)
        self._values.bind(to: self)
        restoreVersions()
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
        self.presets = nextPresets
        if let name {
            self.name = name
        }
        applyInternalValueChange(nextValues)
        persistVersions()
    }

    public func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? nextPresetName : trimmed
        let preset = DialPreset(name: resolvedName, values: dialCopyModel(values))
        presets.append(preset)
        activePresetID = preset.id
        persistVersions()
    }

    public func loadPreset(id: UUID) {
        guard let preset = presets.first(where: { $0.id == id }) else { return }
        activePresetID = id
        applyInternalValueChange(dialCopyModel(preset.values))
        persistVersions()
    }

    public func clearActivePreset() {
        activePresetID = nil
        applyInternalValueChange(dialCopyModel(baseValues))
        persistVersions()
    }

    public func deletePreset(id: UUID) {
        let isDeletingActivePreset = activePresetID == id
        presets.removeAll { $0.id == id }
        versionThumbnails[id.uuidString] = nil
        persistThumbnails()
        if isDeletingActivePreset {
            clearActivePreset()
        }
        persistVersions()
    }

    /// Rename a saved version, or the editable base when id is nil.
    public func renameVersion(id: UUID?, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let id {
            guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
            presets[index].name = name
        } else {
            baseVersionName = name
        }
        persistVersions()
    }

    package func thumbnail(for id: UUID?) -> Data? {
        versionThumbnails[id?.uuidString ?? "base"]
    }

    package func setThumbnail(_ data: Data?, for id: UUID?) {
        guard id == nil || presets.contains(where: { $0.id == id }),
              data == nil || data!.count <= 256 * 1024 else { return }
        versionThumbnails[id?.uuidString ?? "base"] = data
        persistThumbnails()
    }

    private struct VersionsArchive: Codable {
        var base: Model
        var presets: [DialPreset<Model>]
        var activeID: UUID?
        var baseName: String
    }

    private func persistVersions() {
        guard let persistenceKey else { return }
        let archive = VersionsArchive(base: baseValues, presets: presets,
                                      activeID: activePresetID, baseName: baseVersionName)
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
    }

    public func copyInstructionText() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        guard let data = try? encoder.encode(values),
              let json = String(data: data, encoding: .utf8) else {
            return ""
        }

        return DialKitCopyInstruction.make(panelName: name, valuesJSON: json)
    }

    package var nextPresetName: String {
        let names = Set(presets.map(\.name) + [baseVersionName])
        var version = presets.count + 2
        while names.contains("V\(version)") || names.contains("Version \(version)") {
            version += 1
        }
        return "V\(version)"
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
