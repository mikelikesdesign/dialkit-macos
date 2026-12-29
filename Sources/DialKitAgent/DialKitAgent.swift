import Combine
import Foundation
import Network
import OSLog
import DialkitmacOSCore
import DialkitmacOSProtocol

@MainActor
public final class DialKitAgent {
    public static let shared = DialKitAgent()

    private let queue = DispatchQueue(label: "DialKitAgent.network")
    private var connection: NWConnection?
    private var authenticated = false
    private var reportedCredentialError = false
    private var handshakeTimeout: Task<Void, Never>?
    private var receiveBuffer = Data()
    private var upload: (panel: UUID, path: String, transfer: DialKitCopyTransfer)?
    private var storeCancellable: AnyCancellable?
    private var reconnectTask: Task<Void, Never>?
    /// Override to capture a specific view in a multi-window app. Return JPEG or PNG data.
    public var versionThumbnailProvider: (@MainActor () -> Data?)?
    private var overview: DialVersionOverviewPresenter?
    var versionOverviewIsPresented: Bool { overview != nil }
    private var overviewRequestID = UUID()
    private var versionTask: Task<Void, Never>?
    private var thumbnailTasks: [UUID: Task<Void, Never>] = [:]
    private var appName = "App"
    private var host = DialKitConnectionDefaults.host
    private var port = DialKitConnectionDefaults.port
    private var isRunning = false
    private let saveCredential: DialKitSaveCredential?
    private var saveChallenge: UUID?
    private let previewAppID: String?
    // Explicit starts identify a new activation; automatic retries retain it.
    private var previewSession: DialKitPreviewSession?

    private convenience init() {
        self.init(previewAppID: ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
            ? Bundle.main.bundleIdentifier ?? Bundle.main.bundleURL.lastPathComponent
            : nil)
    }

    init(previewAppID: String?, saveCredential: DialKitSaveCredential? = .bundled()) {
        #if DEBUG
        self.saveCredential = saveCredential
        #else
        self.saveCredential = nil
        #endif
        self.previewAppID = previewAppID
    }

    public func start(
        appName: String? = nil,
        host: String = DialKitConnectionDefaults.host,
        port: UInt16 = DialKitConnectionDefaults.port
    ) {
        #if DEBUG && (os(macOS) || targetEnvironment(simulator))
        // Normalize loopback aliases to the inspector's numeric endpoint. Never
        // resolve an arbitrary hostname or keep a previous session on bad input.
        guard [DialKitConnectionDefaults.host, "localhost", "::1", "[::1]"].contains(host.lowercased()), port != 0 else {
            stop()
            return
        }
        let host = DialKitConnectionDefaults.host
        let resolvedAppName = appName ?? Self.defaultAppName
        if let previewAppID {
            // Resuming a canvas may reuse a process superseded by a different
            // preview. Only this explicit activation may reclaim its connection.
            previewSession = DialKitPreviewSession(appID: previewAppID)
        }

        // Calling start() again keeps a healthy connection and refreshes the
        // app name and preview activation. This is common in Xcode Previews, where a
        // `.task` that starts the agent re-runs whenever the view is recreated.
        if isRunning, self.host == host, self.port == port {
            self.appName = resolvedAppName
            if connection == nil { connect() }
            else { sendSnapshot() }
            return
        }

        stop()

        self.appName = resolvedAppName
        self.host = host
        self.port = port
        isRunning = true

        storeCancellable = DialStore.shared.objectWillChange
            .throttle(for: .milliseconds(80), scheduler: DispatchQueue.main, latest: true)
            // objectWillChange fires before the model is updated. Deliver on the
            // next main-queue turn so even the first throttled event reads new values.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.sendSnapshot()
            }

        connect()
        #endif
    }

    public func stop() {
        isRunning = false
        reportedCredentialError = false
        retireConnection()
        reconnectTask?.cancel()
        reconnectTask = nil
        storeCancellable = nil
    }

    private func retireConnection() {
        authenticated = false
        handshakeTimeout?.cancel()
        handshakeTimeout = nil
        saveChallenge = nil
        closeVersionOverview()
        upload = nil
        // A new connection must never inherit this connection's operation queue.
        versionTask?.cancel()
        versionTask = nil
        for task in thumbnailTasks.values { task.cancel() }
        thumbnailTasks.removeAll()
        overviewRequestID = UUID()
        receiveBuffer.removeAll()
        let retired = connection
        connection = nil
        retired?.cancel()
    }

    public func sendSnapshot() {
        sendSnapshot(acknowledging: nil)
    }

    private func sendSnapshot(acknowledging editID: UUID?) {
        guard authenticated else { return }
        if let overview {
            if let panel = DialStore.shared.panels.first(where: { $0.id == overview.panelID }) { overview.refresh(panel) }
            else { closeVersionOverview() }
        }
        var snapshot = DialStore.shared.remoteSnapshot(appName: appName)
        snapshot.previewSession = previewSession
        snapshot.saveCredentialID = saveCredential?.id
        snapshot.acknowledgedEditID = editID
        send(.snapshot(snapshot))
    }

    private func connect() {
        guard isRunning else {
            return
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        receiveBuffer.removeAll()

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            sendLog("Invalid DialKit port: \(port)")
            return
        }

        // Never leave a previous connection alive when replacing it. Its
        // callbacks are ignored by the identity checks below.
        retireConnection()

        // Reread on every attempt, including when the inspector starts second.
        let key: DialKitSessionKey
        do {
            key = try DialKitSessionKey(port: port)
            reportedCredentialError = false
        } catch {
            if !reportedCredentialError, (error as? POSIXError)?.code != .ENOENT {
                reportedCredentialError = true
                Logger(subsystem: "dev.dialkit", category: "Agent").error(
                    "DialKit cannot access a valid local session key. Check App Sandbox permissions and restart the inspector."
                )
            }
            scheduleReconnect()
            return
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: key.parameters())
        self.connection = connection
        handshakeTimeout = Task { @MainActor [weak self, weak connection] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, let connection, self.connection === connection, !self.authenticated else { return }
            self.retireConnection()
            self.scheduleReconnect()
        }

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor [weak self, weak connection] in
                guard let connection else { return }
                self?.handleStateUpdate(state, connection: connection)
            }
        }

        connection.start(queue: queue)
    }

    private func handleStateUpdate(_ state: NWConnection.State, connection: NWConnection) {
        guard self.connection === connection else {
            // Stale callback from a connection that was already replaced or stopped.
            return
        }

        switch state {
        case .ready:
            guard DialKitSessionKey.authenticated(connection) else {
                retireConnection()
                scheduleReconnect()
                return
            }
            handshakeTimeout?.cancel()
            handshakeTimeout = nil
            authenticated = true
            receive(on: connection)
            var snapshot = DialStore.shared.remoteSnapshot(appName: appName)
            snapshot.previewSession = previewSession
            snapshot.saveCredentialID = saveCredential?.id
            send(.hello(snapshot))
        case .waiting, .failed, .cancelled:
            // A refused connection can remain waiting forever, even after the
            // inspector starts. Retire it before retrying so stale callbacks
            // cannot schedule a second reconnect.
            retireConnection()
            scheduleReconnect()
        default:
            break
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            Task { @MainActor [weak self] in
                self?.handleReceive(data: data, isComplete: isComplete, error: error, connection: connection)
            }
        }
    }

    private func handleReceive(data: Data?, isComplete: Bool, error: NWError?, connection: NWConnection) {
        guard self.connection === connection else {
            return
        }

        if let data, !data.isEmpty {
            receiveBuffer.append(data)

            do {
                let messages = try DialKitWireCodec.decodeAvailableMessages(
                    from: &receiveBuffer,
                    as: DialKitInspectorMessage.self,
                    onDecodingError: { error in
                        self.sendLog("Could not decode inspector message: \(error.localizedDescription)")
                    }
                )

                for message in messages {
                    handle(message)
                }
            } catch {
                sendLog("Could not decode inspector message: \(error.localizedDescription)")
                if error as? DialKitWireError == .frameTooLarge {
                    retireConnection()
                    scheduleReconnect()
                    return
                }
            }
        }

        guard error == nil, !isComplete else {
            // The inspector closed the connection (or it failed). Tear it down
            // so the state handler cannot also schedule a competing reconnect.
            retireConnection()
            scheduleReconnect()
            return
        }

        receive(on: connection)
    }

    private func handle(_ message: DialKitInspectorMessage) {
        switch message {
        case let .saveChallenge(nonce):
            guard let saveCredential, host == DialKitConnectionDefaults.host else { return }
            saveChallenge = nonce
            send(.saveProof(saveCredential.proof(nonce)))
        case .requestSnapshot:
            sendSnapshot()
        case let .requestSample(id, path):
            if let value = DialStore.shared.panels.first(where: { $0.id == id })?.sample(path: path) {
                send(.sample(panelID: id, path: path, value: value))
            }
        case .panelCommand, .imageChunk, .setControlValue, .setMotionComponent, .triggerAction, .renameVersion, .requestCopyInstruction,
             .requestKeyedCopyInstruction, .requestSourceEdits, .markSourceSaved:
            // Preserve wire order across delayed captures and version changes.
            let previous = versionTask
            let sourceConnection = connection
            versionTask = Task { @MainActor [weak self] in
                await previous?.value
                guard let self, !Task.isCancelled, self.connection === sourceConnection else { return }
                self.applyMutation(message)
            }
        case let .requestVersionThumbnails(panelID):
            sendVersionThumbnails(panelID: panelID)
            enqueueVersionOperation(message)
        case let .setVersionOverview(panelID, isPresented, _):
            overviewRequestID = UUID()
            if isPresented { enqueueVersionOperation(message) }
            else if overview?.panelID == panelID { overview?.model.dismiss() }
            else { send(.versionOverviewState(panelID: panelID, isPresented: false)) }
        case .savePreset, .loadPreset, .clearActivePreset, .deletePreset, .captureVersionThumbnail:
            enqueueVersionOperation(message)
        }
    }

    private func applyMutation(_ message: DialKitInspectorMessage) {
        switch message {
        case let .panelCommand(id, command):
            DialStore.shared.panels.first { $0.id == id }?.perform(command)
            sendSnapshot()
        case let .imageChunk(id, path, index, data, isLast):
            if index == 0 { upload = (id, path, DialKitCopyTransfer()) }
            guard upload?.panel == id, upload?.path == path else { return }
            do {
                if let url = try upload?.transfer.append(index: index, chunk: data, isLast: isLast) {
                    upload = nil
                    guard url.hasPrefix("data:image/"), url.utf8.count <= 14_000_000 else { return }
                    // Only an image control can receive a large data URL.
                    if let panel = DialStore.shared.panels.first(where: { $0.id == id }) {
                        panel.setUploadedImage(path: path, url: url)
                        sendSnapshot()
                    }
                }
            } catch {
                upload = nil
                sendLog("Image transfer failed.")
            }
        case let .setControlValue(panelID, path, value, editID):
            _ = DialStore.shared.setRemoteControlValue(panelID: panelID, path: path, value: value)
            sendSnapshot(acknowledging: editID)
        case let .setMotionComponent(panelID, path, component, editID):
            _ = DialStore.shared.setRemoteMotionComponent(panelID: panelID, path: path, component: component)
            sendSnapshot(acknowledging: editID)
        case let .triggerAction(panelID, path):
            if DialStore.shared.triggerRemoteAction(panelID: panelID, path: path) {
                sendSnapshot()
            }
        case let .renameVersion(panelID, presetID, name):
            DialStore.shared.panels.first { $0.id == panelID }?.renameVersion(id: presetID, name: name)
            sendSnapshot()
        case let .requestCopyInstruction(panelID, requestID):
            sendCopyInstruction(panelID: panelID, requestID: requestID, keys: nil)
        case let .requestKeyedCopyInstruction(panelID, requestID, keys):
            sendCopyInstruction(panelID: panelID, requestID: requestID, keys: Set(keys))
        case let .requestSourceEdits(panelID, requestID):
            guard let panel = DialStore.shared.panels.first(where: { $0.id == panelID }) else {
                send(.sourceEditsFailed(requestID: requestID, reason: "The panel is no longer available."))
                return
            }
            guard let saveCredential, let saveChallenge, let site = panel.sourceSite,
                  let payload = try? JSONEncoder().encode(DialKitSavePayload(
                    requestID: requestID, panelID: panelID, site: site,
                    edits: panel.sourceEdits.map { $0.withoutImageData })) else {
                send(.sourceEditsFailed(requestID: requestID, reason: "Source saving is unavailable."))
                return
            }
            let reply = DialKitAgentMessage.signedSourceEdits(
                payload: payload, proof: saveCredential.proof(saveChallenge, payload: payload))
            guard (try? DialKitWireCodec.encode(reply)) != nil else {
                send(.sourceEditsFailed(requestID: requestID, reason: "The changed values are too large to send."))
                return
            }
            send(reply)
        case let .markSourceSaved(panelID, edits):
            guard let panel = DialStore.shared.panels.first(where: { $0.id == panelID }) else { return }
            panel.markSourceSaved(edits)
            if edits.first?.presetID == panel.activePresetID, panel.thumbnail(for: panel.activePresetID) == nil {
                let data = panel.hasEdits() ? nil : captureThumbnail()
                panel.setThumbnail(data, for: panel.activePresetID)
                send(.versionThumbnail(panelID: panelID, presetID: panel.activePresetID, data: data))
            }
            sendSnapshot()
        default: break
        }
    }

    private func sendCopyInstruction(panelID: UUID, requestID: UUID, keys: Set<String>?) {
        guard let panel = DialStore.shared.panels.first(where: { $0.id == panelID }) else {
            send(.copyInstructionFailed(requestID: requestID, reason: "The panel is no longer available."))
            return
        }
        let text = keys.map { panel.copyInstructionText(keys: $0) } ?? panel.copyInstructionText
        guard !text.isEmpty, text.utf8.count <= DialKitCopyTransfer.maximumBytes else {
            send(.copyInstructionFailed(requestID: requestID, reason: "Could not export parameters within the 16 MiB copy limit."))
            return
        }
        let data = Data(text.utf8)
        for offset in stride(from: 0, to: data.count, by: DialKitCopyTransfer.chunkBytes) {
            let end = min(data.count, offset + DialKitCopyTransfer.chunkBytes)
            send(.copyInstructionChunk(requestID: requestID, index: offset / DialKitCopyTransfer.chunkBytes,
                                       data: data.subdata(in: offset..<end), isLast: end == data.count))
        }
    }

    private func captureThumbnail() -> Data? {
        let capture = { self.versionThumbnailProvider.map { $0() } ?? DialVersionCapture.capture() }
        let data = overview.map { $0.withoutOverlay(capture) } ?? capture()
        guard let data, data.count <= 256 * 1024 else { return nil }
        return data
    }

    private func closeVersionOverview() {
        guard let overview else { return }
        overview.close()
        self.overview = nil
        send(.versionOverviewState(panelID: overview.panelID, isPresented: false))
    }

    private func showVersionOverview(_ panel: AnyDialPanelBox, dark: Bool) {
        closeVersionOverview()
        let presenter = DialVersionOverviewPresenter(panel: panel, dark: dark, onSelect: { [weak self, weak panel] key in
            guard let self, let panel else { return }
            if let id = UUID(uuidString: key) { panel.loadPreset(id: id) }
            else { panel.clearActivePreset() }
            self.sendSnapshot()
        }, onRename: { [weak self, weak panel] key, name in
            guard let self, let panel else { return }
            panel.renameVersion(id: UUID(uuidString: key), name: name)
            self.sendSnapshot()
        }, onClose: { [weak self] in self?.closeVersionOverview() })
        guard presenter.present() else {
            send(.versionOverviewState(panelID: panel.id, isPresented: false))
            sendLog("Open the app window to browse versions.")
            return
        }
        overview = presenter
        send(.versionOverviewState(panelID: panel.id, isPresented: true))
    }

    private func sendVersionThumbnails(panelID: UUID) {
        guard let panel = DialStore.shared.panels.first(where: { $0.id == panelID }) else { return }
        for id in [Optional<UUID>.none] + panel.presets.map({ Optional($0.id) }) {
            send(.versionThumbnail(panelID: panelID, presetID: id, data: panel.thumbnail(for: id)))
        }
    }

    // Serialize version operations so rapid saves and selections cannot attach a
    // capture to a different version. The main actor remains free to render.
    private func enqueueVersionOperation(_ message: DialKitInspectorMessage) {
        let previous = versionTask
        let sourceConnection = connection
        let overviewRequestID = self.overviewRequestID
        versionTask = Task { @MainActor [weak self] in
            await previous?.value
            // Discard stale predecessors before their render delay, so retired
            // chains drain promptly even though cancelling the tail isn't recursive.
            guard !Task.isCancelled, self?.connection === sourceConnection else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self, !Task.isCancelled, self.connection === sourceConnection else { return }
            switch message {
            case let .loadPreset(panelID, presetID) where self.overview?.panelID == panelID:
                self.overview?.model.select(presetID.uuidString)
                return
            case let .clearActivePreset(panelID) where self.overview?.panelID == panelID:
                self.overview?.model.select("base")
                return
            case let .savePreset(panelID, _) where self.overview?.panelID == panelID: return
            default: break
            }
            let panelID: UUID
            switch message {
            case let .savePreset(id, _), let .loadPreset(id, _), let .clearActivePreset(id),
                 let .deletePreset(id, _), let .captureVersionThumbnail(id), let .requestVersionThumbnails(id),
                 let .setVersionOverview(id, _, _): panelID = id
            default: return
            }
            guard let panel = DialStore.shared.panels.first(where: { $0.id == panelID }) else { return }
            if case .setVersionOverview = message, overviewRequestID != self.overviewRequestID { return }
            @MainActor func captureCurrentVersion() {
                let id = panel.activePresetID
                if panel.hasEdits() || panel.thumbnail(for: id) == nil {
                    panel.setThumbnail(self.captureThumbnail(), for: id)
                }
            }
            switch message {
            case let .savePreset(_, name):
                self.send(.versionCaptureFrame(DialVersionCapture.desktopFrame))
                panel.newVersion(name, self.captureThumbnail())
            case let .loadPreset(_, id):
                guard id != panel.activePresetID, panel.presets.contains(where: { $0.id == id }) else { return }
                captureCurrentVersion()
                panel.loadPreset(id: id)
            case .clearActivePreset:
                guard panel.activePresetID != nil else { return }
                captureCurrentVersion()
                panel.clearActivePreset()
            case let .deletePreset(_, id): panel.deletePreset(id: id)
            case .setVersionOverview:
                // The grid shows the live design, so keep those edits with its card.
                captureCurrentVersion()
                panel.keepEdits()
            case .requestVersionThumbnails:
                // Reconnecting with an unfinished draft must not replace its original preview.
                guard !panel.hasEdits() else { return }
                captureCurrentVersion()
            case .captureVersionThumbnail:
                panel.setThumbnail(self.captureThumbnail(), for: panel.activePresetID)
            default: break
            }
            self.sendSnapshot()
            self.sendVersionThumbnails(panelID: panelID)
            if case let .setVersionOverview(_, _, dark) = message {
                self.showVersionOverview(panel, dark: dark)
            }
            if self.overview != nil { return }
            // A version without a capture gets one once its UI has settled.
            let selectedID = panel.activePresetID
            let controls = panel.remoteSnapshot.controls
            self.thumbnailTasks[panelID]?.cancel()
            if panel.thumbnail(for: selectedID) == nil && !panel.hasEdits() {
                // Waiting for a preview must not delay subsequent edits.
                self.thumbnailTasks[panelID] = Task { @MainActor [weak self, weak panel] in
                    do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
                    guard let self, let panel, self.connection === sourceConnection,
                          DialStore.shared.panels.contains(where: { $0 === panel }),
                          panel.activePresetID == selectedID, !panel.hasEdits(),
                          panel.remoteSnapshot.controls == controls else { return }
                    let fresh = self.captureThumbnail()
                    panel.setThumbnail(fresh, for: selectedID)
                    self.send(.versionThumbnail(panelID: panelID, presetID: selectedID, data: fresh))
                    self.thumbnailTasks[panelID] = nil
                }
            }
        }
    }

    private func send(_ message: DialKitAgentMessage) {
        guard authenticated, let connection else {
            return
        }

        do {
            let outgoing: DialKitAgentMessage
            switch message {
            case let .hello(snapshot), let .snapshot(snapshot):
                let cleaned = snapshot.removingInvalidControls()
                if !cleaned.paths.isEmpty {
                    sendLog("Ignored invalid controls: \(cleaned.paths.prefix(10).joined(separator: ", "))")
                }
                if case .hello = message { outgoing = .hello(cleaned.snapshot) }
                else { outgoing = .snapshot(cleaned.snapshot) }
            case .sample, .log, .versionThumbnail, .versionOverviewState, .versionCaptureFrame,
                 .copyInstructionChunk, .copyInstructionFailed, .sourceEdits, .sourceEditsFailed,
                 .saveProof, .signedSourceEdits: outgoing = message
            }
            let data = try DialKitWireCodec.encode(outgoing)
            connection.send(content: data, completion: .contentProcessed { [weak self, weak connection] error in
                guard error != nil else { return }
                Task { @MainActor [weak self, weak connection] in
                    guard let self, let connection, self.connection === connection else { return }
                    self.retireConnection()
                    self.scheduleReconnect()
                }
            })
        } catch {
            sendLog("Could not encode agent message: \(error.localizedDescription)")
        }
    }

    private func sendLog(_ text: String) {
        guard authenticated, let connection else {
            return
        }

        guard let data = try? DialKitWireCodec.encode(DialKitAgentMessage.log(text)) else {
            return
        }

        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func scheduleReconnect() {
        guard isRunning else {
            return
        }

        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            self?.connect()
        }
    }

    private static var defaultAppName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "App"
    }
}
