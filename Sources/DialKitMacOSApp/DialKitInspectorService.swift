import Combine
import Foundation
import Network
import DialkitmacOSProtocol

@MainActor
final class DialKitInspectorService: ObservableObject {
    @Published private(set) var snapshot: DialKitSessionSnapshot?
    @Published private(set) var status = "Waiting for app"
    @Published private(set) var lastLog: String?

    // An unavailable capture is a completed response, distinct from one still in flight.
    struct ThumbnailResponse { let data: Data? }
    @Published private(set) var versionThumbnails: [UUID: [String: ThumbnailResponse]] = [:]
    private(set) var versionCaptureFrame: CGRect?
    @Published private(set) var thumbnailRevision = 0
    @Published private(set) var versionOverviewPanelID: UUID?

    func setVersionOverview(panelID: UUID, isPresented: Bool, dark: Bool) {
        versionOverviewPanelID = isPresented ? panelID : nil
        send(.setVersionOverview(panelID: panelID, isPresented: isPresented, dark: dark))
    }
    private var requestedThumbnailPanels: Set<UUID> = []

    func thumbnail(panelID: UUID, presetID: UUID?) -> Data? {
        versionThumbnails[panelID]?[presetID?.uuidString ?? "base"]?.data
    }

    func captureVersionThumbnail(panelID: UUID) {
        send(.captureVersionThumbnail(panelID: panelID))
    }

    func renameVersion(panelID: UUID, presetID: UUID?, name: String) {
        send(.renameVersion(panelID: panelID, presetID: presetID, name: name))
    }

    private let queue = DispatchQueue(label: "DialKitInspector.network")
    private var listener: NWListener?
    private var connection: NWConnection?
    private var receiveBuffer = Data()
    private var handshakeTimeout: Task<Void, Never>?
    private var healthCheck: Task<Void, Never>?
    private var lastSnapshotAt: ContinuousClock.Instant?
    private let healthCheckInterval: Duration
    private let responseTimeout: Duration
    private let copyResponseTimeout: Duration
    private final class Candidate {
        let connection: NWConnection
        var buffer = Data()
        var timeout: Task<Void, Never>?

        init(_ connection: NWConnection) { self.connection = connection }
        deinit { timeout?.cancel() }
    }
    private var candidates: [ObjectIdentifier: Candidate] = [:]
    private var latestPreviewSessions: [String: DialKitPreviewSession] = [:]
    @Published private(set) var listeningPort: UInt16?
    private let port: UInt16?
    private struct ControlAddress: Hashable {
        let panelID: UUID
        let path: String
    }
    private var latestEdits: [ControlAddress: UUID] = [:]
    private struct CopyRequest {
        let id: UUID
        var transfer = DialKitCopyTransfer()
        let continuation: CheckedContinuation<String, Error>
    }
    private var copyRequest: CopyRequest?
    private var copyTimeout: Task<Void, Never>?

    /// The copy text for `panel`, limited to `keys` when given (the values Save changes
    /// couldn't write). An app that can't limit the copy returns the full text.
    func requestCopyInstruction(for panel: DialKitPanelSnapshot, keys: Set<String>? = nil) async throws -> String {
        guard panel.supportsCopyInstructionRequests == true else { return copyInstructionText(for: panel) }
        guard connection != nil else { throw DialKitCopyTransferError.unavailable }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                finishCopy(.failure(CancellationError()))
                copyRequest = CopyRequest(id: id, continuation: continuation)
                copyTimeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: self?.copyResponseTimeout ?? .seconds(10)) } catch { return }
                    guard self?.copyRequest?.id == id else { return }
                    self?.finishCopy(.failure(DialKitCopyTransferError.timedOut))
                }
                if let keys, panel.sourceSite != nil {
                    send(.requestKeyedCopyInstruction(panelID: panel.id, requestID: id, keys: keys.sorted()))
                } else {
                    send(.requestCopyInstruction(panelID: panel.id, requestID: id))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.copyRequest?.id == id else { return }
                self?.finishCopy(.failure(CancellationError()))
            }
        }
    }

    private struct SourceEditsRequest {
        let continuation: CheckedContinuation<[DialKitSourceEdit], Error>
        let timeout: Task<Void, Never>
    }
    /// One pending request per Save press, so saving a second panel never cancels the first.
    private var sourceEditsRequests: [UUID: SourceEditsRequest] = [:]

    /// The values of `panelID` that differ from its code, for Save changes.
    func requestSourceEdits(panelID: UUID) async throws -> [DialKitSourceEdit] {
        guard connection != nil else { throw DialKitSourceEditsError.unavailable }
        guard sourceEditsRequests.count < 8 else { throw DialKitSourceEditsError.rejected("Too many saves at once; try again.") }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let timeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: self?.copyResponseTimeout ?? .seconds(10)) } catch { return }
                    self?.finishSourceEdits(id, .failure(DialKitSourceEditsError.timedOut))
                }
                sourceEditsRequests[id] = SourceEditsRequest(continuation: continuation, timeout: timeout)
                send(.requestSourceEdits(panelID: panelID, requestID: id))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finishSourceEdits(id, .failure(CancellationError()))
            }
        }
    }

    /// Tell the app these values are in its code now, so Save changes turns off until the next edit.
    func markSourceSaved(panelID: UUID, edits: [DialKitSourceEdit]) {
        guard !edits.isEmpty else { return }
        send(.markSourceSaved(panelID: panelID, edits: edits))
    }

    /// Show a note in the footer, such as what Save changes wrote.
    func note(_ text: String) {
        lastLog = text
    }

    private func finishSourceEdits(_ id: UUID, _ result: Result<[DialKitSourceEdit], Error>) {
        guard let pending = sourceEditsRequests.removeValue(forKey: id) else { return }
        pending.timeout.cancel()
        pending.continuation.resume(with: result)
    }

    private func failAllSourceEdits() {
        for id in Array(sourceEditsRequests.keys) {
            finishSourceEdits(id, .failure(DialKitSourceEditsError.unavailable))
        }
    }

    private func finishCopy(_ result: Result<String, Error>) {
        let pending = copyRequest
        copyRequest = nil
        copyTimeout?.cancel()
        copyTimeout = nil
        pending?.continuation.resume(with: result)
    }

    init(
        port: UInt16? = DialKitConnectionDefaults.port,
        healthCheckInterval: Duration = .seconds(2),
        responseTimeout: Duration = .seconds(8),
        copyResponseTimeout: Duration = .seconds(10)
    ) {
        self.port = port
        self.healthCheckInterval = healthCheckInterval
        self.responseTimeout = responseTimeout
        self.copyResponseTimeout = copyResponseTimeout
        startListening()
    }

    deinit {
        copyTimeout?.cancel()
        copyRequest?.continuation.resume(throwing: DialKitCopyTransferError.unavailable)
        for request in sourceEditsRequests.values {
            request.timeout.cancel()
            request.continuation.resume(throwing: DialKitSourceEditsError.unavailable)
        }
        handshakeTimeout?.cancel()
        healthCheck?.cancel()
        listener?.cancel()
        connection?.cancel()
        for candidate in candidates.values { candidate.connection.cancel() }
    }

    func requestSnapshot() {
        if listener == nil { startListening() }
        send(.requestSnapshot)
    }

    @discardableResult
    func setControlValue(panelID: UUID, path: String, value: DialKitControlValue) -> UUID {
        let editID = UUID()
        latestEdits[ControlAddress(panelID: panelID, path: path)] = editID
        send(.setControlValue(panelID: panelID, path: path, value: value, editID: editID))
        return editID
    }

    func triggerAction(panelID: UUID, path: String) {
        send(.triggerAction(panelID: panelID, path: path))
    }

    @discardableResult
    func setMotionComponent(panelID: UUID, path: String, component: DialKitMotionComponent) -> UUID {
        let editID = UUID()
        latestEdits[ControlAddress(panelID: panelID, path: path)] = editID
        send(.setMotionComponent(panelID: panelID, path: path, component: component, editID: editID))
        return editID
    }

    func acknowledgesLatestEdit(_ snapshot: DialKitSessionSnapshot, panelID: UUID, path: String) -> Bool {
        guard let editID = snapshot.acknowledgedEditID else { return false }
        return latestEdits[ControlAddress(panelID: panelID, path: path)] == editID
    }

    func savePreset(panelID: UUID, name: String) {
        send(.savePreset(panelID: panelID, name: name))
    }

    func loadPreset(panelID: UUID, presetID: UUID) {
        send(.loadPreset(panelID: panelID, presetID: presetID))
    }

    func clearActivePreset(panelID: UUID) {
        send(.clearActivePreset(panelID: panelID))
    }

    func deletePreset(panelID: UUID, presetID: UUID) {
        send(.deletePreset(panelID: panelID, presetID: presetID))
    }

    private func startListening() {
        guard listener == nil else {
            return
        }

        do {
            let nwPort: NWEndpoint.Port
            if let port {
                guard let validatedPort = NWEndpoint.Port(rawValue: port) else {
                    status = "Invalid port \(port)"
                    return
                }
                nwPort = validatedPort
            } else {
                nwPort = .any
            }

            // Bind to loopback only. The inspector is a local development tool and
            // must not accept connections from other machines on the network.
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(
                host: NWEndpoint.Host(DialKitConnectionDefaults.host),
                port: nwPort
            )

            let listener = try NWListener(using: parameters)
            self.listener = listener
            status = "Starting listener"

            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.accept(connection)
                }
            }

            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.handleListenerState(state)
                }
            }

            listener.start(queue: queue)
        } catch {
            status = "Could not listen: \(error.localizedDescription)"
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            listeningPort = listener?.port?.rawValue
            status = connection == nil ? "Listening on \(DialKitConnectionDefaults.host):\(listeningPort ?? 0)" : status
        case let .failed(error):
            listener?.cancel()
            listener = nil
            listeningPort = nil
            if error == .posix(.EADDRINUSE) {
                status = "Another DialKit inspector is already running. Close it, then Refresh."
            } else {
                status = "Listener failed: \(error.localizedDescription)"
            }
        default:
            break
        }
    }

    private func accept(_ newConnection: NWConnection) {
        // Ordinary apps retain their connection. A newer preview of the same
        // app may take over, but only after a complete, bounded handshake.
        guard connection == nil else {
            if snapshot?.previewSession != nil {
                inspectCandidate(newConnection)
            } else {
                newConnection.cancel()
            }
            return
        }
        adopt(newConnection)
    }

    private func adopt(_ newConnection: NWConnection, initial: DialKitSessionSnapshot? = nil, buffer: Data = Data()) {
        finishCopy(.failure(DialKitCopyTransferError.unavailable))
        failAllSourceEdits()
        connection?.cancel()
        connection = newConnection
        latestEdits.removeAll()
        versionThumbnails.removeAll()
        versionOverviewPanelID = nil
        versionCaptureFrame = nil
        requestedThumbnailPanels.removeAll()
        snapshot = nil
        lastLog = nil
        receiveBuffer = buffer
        status = "Connecting..."
        lastSnapshotAt = nil
        healthCheck?.cancel()
        handshakeTimeout?.cancel()
        handshakeTimeout = Task { @MainActor [weak self, weak newConnection] in
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
            guard let self, let newConnection,
                  self.connection === newConnection, self.snapshot == nil else { return }
            self.dropCurrentConnection()
        }

        newConnection.stateUpdateHandler = { [weak self, weak newConnection] state in
            Task { @MainActor [weak self, weak newConnection] in
                guard let newConnection else { return }
                self?.handleConnectionState(state, connection: newConnection)
            }
        }

        if let initial { handle(.hello(initial)) }
        startHealthCheck(for: newConnection)
        receive(on: newConnection)
        if initial == nil { newConnection.start(queue: queue) }
    }

    private func startHealthCheck(for connection: NWConnection) {
        let interval = healthCheckInterval
        healthCheck = Task { @MainActor [weak self, weak connection] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) }
                catch { return }
                guard let self, let connection, self.connection === connection else { return }
                // The initial handshake has its own timeout. Once connected,
                // require actual app responses, not merely an open TCP socket.
                guard let lastSnapshotAt = self.lastSnapshotAt else { continue }
                if lastSnapshotAt.duration(to: .now) >= self.responseTimeout {
                    self.dropCurrentConnection()
                    return
                }
                self.send(.requestSnapshot)
            }
        }
    }

    private func inspectCandidate(_ connection: NWConnection) {
        guard candidates.count < 8 else { connection.cancel(); return }
        let candidate = Candidate(connection)
        let key = ObjectIdentifier(connection)
        candidates[key] = candidate
        candidate.timeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
            self?.discardCandidate(key)
        }
        receiveCandidate(candidate)
        connection.start(queue: queue)
    }

    private func discardCandidate(_ key: ObjectIdentifier) {
        guard let candidate = candidates.removeValue(forKey: key) else { return }
        candidate.timeout?.cancel()
        candidate.connection.cancel()
    }

    private func receiveCandidate(_ candidate: Candidate) {
        let key = ObjectIdentifier(candidate.connection)
        candidate.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self, let candidate = self.candidates[key] else { return }
                guard error == nil, !complete else { self.discardCandidate(key); return }
                if let data { candidate.buffer.append(data) }
                do {
                    let messages = try DialKitWireCodec.decodeAvailableMessages(from: &candidate.buffer, as: DialKitAgentMessage.self)
                    if let first = messages.first {
                        guard case let .hello(incoming) = first,
                              let preview = incoming.previewSession,
                              !self.isRetired(preview),
                              self.canReplaceCurrentSession(with: preview) else {
                            self.discardCandidate(key)
                            return
                        }
                        self.candidates[key] = nil
                        candidate.timeout?.cancel()
                        self.adopt(candidate.connection, initial: incoming, buffer: candidate.buffer)
                        for message in messages.dropFirst() {
                            guard self.connection === candidate.connection else { return }
                            self.handle(message)
                        }
                        return
                    }
                } catch {
                    self.discardCandidate(key)
                    return
                }
                self.receiveCandidate(candidate)
            }
        }
    }

    private func canReplaceCurrentSession(with preview: DialKitPreviewSession) -> Bool {
        if connection == nil { return true }
        guard let current = snapshot?.previewSession else { return false }
        return current.appID == preview.appID && preview.startedAt > current.startedAt
    }

    private func isRetired(_ preview: DialKitPreviewSession) -> Bool {
        guard let latest = latestPreviewSessions[preview.appID] else { return false }
        return preview.id != latest.id && preview.startedAt <= latest.startedAt
    }

    private func handleConnectionState(_ state: NWConnection.State, connection: NWConnection) {
        guard self.connection === connection else {
            return
        }

        switch state {
        case .ready:
            status = snapshot.map { "Connected to \($0.appName)" } ?? "Connected"
            requestSnapshot()
        case .failed, .cancelled:
            dropCurrentConnection()
        default:
            break
        }
    }

    private func dropCurrentConnection() {
        finishCopy(.failure(DialKitCopyTransferError.unavailable))
        failAllSourceEdits()
        healthCheck?.cancel()
        healthCheck = nil
        lastSnapshotAt = nil
        handshakeTimeout?.cancel()
        handshakeTimeout = nil
        connection?.cancel()
        connection = nil
        latestEdits.removeAll()
        versionThumbnails.removeAll()
        versionOverviewPanelID = nil
        versionCaptureFrame = nil
        requestedThumbnailPanels.removeAll()
        snapshot = nil
        receiveBuffer.removeAll()
        status = "Waiting for app"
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
            // Stale callback from a connection that has already been replaced.
            return
        }

        if let data, !data.isEmpty {
            receiveBuffer.append(data)

            do {
                let messages = try DialKitWireCodec.decodeAvailableMessages(
                    from: &receiveBuffer,
                    as: DialKitAgentMessage.self,
                    onDecodingError: { error in
                        self.lastLog = "Could not decode app message: \(error.localizedDescription)"
                    }
                )

                for message in messages {
                    handle(message)
                    guard self.connection === connection else { return }
                }
            } catch {
                lastLog = "Could not decode app message: \(error.localizedDescription)"
                if error as? DialKitWireError == .frameTooLarge {
                    dropCurrentConnection()
                    return
                }
            }
        }

        guard error == nil, !isComplete else {
            dropCurrentConnection()
            return
        }

        receive(on: connection)
    }

    func handle(_ message: DialKitAgentMessage) {
        switch message {
        case let .hello(snapshot), let .snapshot(snapshot):
            if let preview = snapshot.previewSession {
                guard !isRetired(preview) else { dropCurrentConnection(); return }
                latestPreviewSessions[preview.appID] = preview
            }
            handshakeTimeout?.cancel()
            handshakeTimeout = nil
            lastSnapshotAt = .now
            self.snapshot = snapshot
            let panelIDs = Set(snapshot.panels.map(\.id))
            versionThumbnails = versionThumbnails.filter { panelIDs.contains($0.key) }
            requestedThumbnailPanels.formIntersection(panelIDs)
            for panel in snapshot.panels {
                let keys = Set(panel.presets.map { $0.id.uuidString } + ["base"])
                if let images = versionThumbnails[panel.id] {
                    let retained = images.filter { keys.contains($0.key) }
                    if retained.count != images.count { versionThumbnails[panel.id] = retained }
                }
                if panel.supportsVersionGallery == true, requestedThumbnailPanels.insert(panel.id).inserted {
                    send(.requestVersionThumbnails(panelID: panel.id))
                }
            }
            status = "Connected to \(snapshot.appName)"
        case let .versionCaptureFrame(frame):
            if let frame, [frame.x, frame.y, frame.width, frame.height].allSatisfy({ $0.isFinite }),
               frame.width > 0, frame.height > 0, frame.width <= 32768, frame.height <= 32768,
               abs(frame.x) <= 65536, abs(frame.y) <= 65536 {
                versionCaptureFrame = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            } else { versionCaptureFrame = nil }
        case let .versionOverviewState(panelID, isPresented):
            if isPresented { versionOverviewPanelID = panelID }
            else if versionOverviewPanelID == panelID { versionOverviewPanelID = nil }
        case let .versionThumbnail(panelID, presetID, data):
            guard let panel = snapshot?.panels.first(where: { $0.id == panelID }),
                  presetID == nil || panel.presets.contains(where: { $0.id == presetID }),
                  data == nil || data!.count <= 256 * 1024 else { return }
            versionThumbnails[panelID, default: [:]][presetID?.uuidString ?? "base"] = ThumbnailResponse(data: data)
            thumbnailRevision &+= 1
        case let .log(text):
            lastLog = text
        case let .copyInstructionChunk(requestID, index, data, isLast):
            guard copyRequest?.id == requestID else { return }
            do {
                if let text = try copyRequest?.transfer.append(index: index, chunk: data, isLast: isLast) {
                    finishCopy(.success(text))
                }
            } catch { finishCopy(.failure(error)) }
        case let .copyInstructionFailed(requestID, reason):
            guard copyRequest?.id == requestID else { return }
            finishCopy(.failure(DialKitCopyTransferError.rejected(reason)))
        case let .sourceEdits(requestID, edits):
            finishSourceEdits(requestID, .success(edits))
        case let .sourceEditsFailed(requestID, reason):
            finishSourceEdits(requestID, .failure(DialKitSourceEditsError.rejected(reason)))
        }
    }

    private func send(_ message: DialKitInspectorMessage) {
        guard let connection else {
            return
        }

        do {
            let data = try DialKitWireCodec.encode(message)
            connection.send(content: data, completion: .contentProcessed { [weak self, weak connection] error in
                guard error != nil else { return }
                Task { @MainActor [weak self, weak connection] in
                    guard let self, let connection, self.connection === connection else { return }
                    self.dropCurrentConnection()
                }
            })
        } catch {
            lastLog = "Could not encode inspector message: \(error.localizedDescription)"
        }
    }
}
