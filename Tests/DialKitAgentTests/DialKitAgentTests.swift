import Combine
import Network
import XCTest
import DialkitmacOSCore
import DialkitmacOSProtocol
@testable import DialkitmacOSAgent

@MainActor
final class DialKitAgentTests: XCTestCase {
    private var inspector: FakeInspector!

    override func setUp() async throws {
        try await super.setUp()
        inspector = FakeInspector()
        try await inspector.start()
    }

    override func tearDown() async throws {
        DialKitAgent.shared.stop()
        inspector.stop()
        inspector = nil
        try await super.tearDown()
    }

    func testAgentWithholdsHelloWhenInspectorHasTheWrongKey() async throws {
        let wrong = FakeInspector()
        try await wrong.start(mismatchedKey: true)
        defer { wrong.stop() }
        DialKitAgent.shared.start(appName: "Private", port: wrong.port)
        try await wrong.waitForAccepts(2)
        XCTAssertTrue(wrong.helloAppNames.isEmpty)
    }

    func testAppStartedBeforeInspectorEventuallyConnects() async throws {
        let port = inspector.port
        inspector.stop()
        try await Task.sleep(for: .milliseconds(200))
        DialKitAgent.shared.start(appName: "Started first", port: port)
        // Leave enough time for retries to encounter connection refused.
        try await Task.sleep(for: .seconds(2))
        try await inspector.start(port: port)
        try await inspector.waitForAccepts(1, timeout: 5)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(inspector.helloAppNames, ["Started first"])
    }

    func testInspectorCanRestartAfterReconnectAlreadyEncounteredRefusal() async throws {
        let port = inspector.port
        DialKitAgent.shared.start(appName: "Restart", port: port)
        try await inspector.waitForAccepts(1)
        inspector.stop()
        try await Task.sleep(for: .seconds(2.5))
        try await inspector.start(port: port)
        try await inspector.waitForAccepts(2, timeout: 5)
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(inspector.acceptCount, 2)
        XCTAssertEqual(inspector.helloAppNames.last, "Restart")
    }

    func testStopWhileWaitingCancelsRetries() async throws {
        let port = inspector.port
        inspector.stop()
        try await Task.sleep(for: .milliseconds(200))
        DialKitAgent.shared.start(appName: "Stopped", port: port)
        try await Task.sleep(for: .milliseconds(200))
        DialKitAgent.shared.stop()
        try await inspector.start(port: port)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(inspector.acceptCount, 0)
    }

    func testRepeatedStartWithSameEndpointKeepsSingleConnection() async throws {
        DialKitAgent.shared.start(appName: "Test", port: inspector.port)
        DialKitAgent.shared.start(appName: "Test", port: inspector.port)
        try await Task.sleep(for: .milliseconds(300))
        DialKitAgent.shared.start(appName: "Test Preview", port: inspector.port)

        try await Task.sleep(for: .seconds(2.5))

        XCTAssertEqual(inspector.acceptCount, 1, "start() with the same endpoint must not open a new connection")
        XCTAssertEqual(inspector.helloAppNames.first, "Test")
    }

    func testAgentReconnectsExactlyOnceAfterInspectorDropsConnection() async throws {
        DialKitAgent.shared.start(appName: "Test", port: inspector.port)
        try await inspector.waitForAccepts(1)

        inspector.dropCurrentConnection()
        try await Task.sleep(for: .seconds(2.5))

        XCTAssertEqual(inspector.acceptCount, 2, "agent should reconnect once, not repeatedly")
    }

    func testAgentReconnectsAfterOversizedInspectorMessage() async throws {
        DialKitAgent.shared.start(appName: "Test", port: inspector.port)
        try await inspector.waitForAccepts(1)
        inspector.sendToCurrentConnection(Data(repeating: 65, count: DialKitWireCodec.maximumFrameBytes + 1))
        try await inspector.waitForAccepts(2)
        XCTAssertEqual(inspector.acceptCount, 2)
    }

    func testReconnectDiscardsPendingVersionOperations() async throws {
        try await checkPendingVersionOperations(oversizedFrame: false)
    }

    func testOversizedFrameDiscardsPendingVersionOperations() async throws {
        try await checkPendingVersionOperations(oversizedFrame: true)
    }

    private func checkPendingVersionOperations(oversizedFrame: Bool) async throws {
        struct Model: Codable, Equatable { var value = 10.0 }
        let panel = DialPanelState(name: "Queued versions", initial: Model(), controls: [
            .slider("value", keyPath: \.value, range: 0...100)
        ])
        panel.savePreset(named: "Saved")
        let saved = try XCTUnwrap(panel.activePresetID)
        panel.clearActivePreset()
        let agent = DialKitAgent.shared
        agent.versionThumbnailProvider = { Data([1]) }
        defer { agent.versionThumbnailProvider = nil }
        var receivedValues: [Double] = []
        let subscription = panel.$values.sink { receivedValues.append($0.value) }
        defer { subscription.cancel() }
        agent.start(appName: "Queued versions", port: inspector.port)
        try await waitUntil { self.inspector.helloAppNames.count == 1 }

        var queued = Data()
        for _ in 0..<20 {
            queued.append(try DialKitWireCodec.encode(DialKitInspectorMessage.loadPreset(panelID: panel.id, presetID: saved)))
        }
        queued.append(try DialKitWireCodec.encode(DialKitInspectorMessage.setControlValue(
            panelID: panel.id, path: "value", value: .number(99))))
        inspector.sendToCurrentConnection(queued)
        try await waitUntil { panel.activePresetID == saved }
        if oversizedFrame {
            inspector.sendToCurrentConnection(Data(repeating: 65, count: DialKitWireCodec.maximumFrameBytes + 1))
        } else {
            inspector.dropCurrentConnection()
        }
        try await waitUntil { self.inspector.helloAppNames.count == 2 }

        // Both a new version operation and a subsequent edit must run promptly.
        var fresh = try DialKitWireCodec.encode(DialKitInspectorMessage.savePreset(panelID: panel.id, name: "After reconnect"))
        fresh.append(try DialKitWireCodec.encode(DialKitInspectorMessage.setControlValue(
            panelID: panel.id, path: "value", value: .number(42))))
        inspector.sendToCurrentConnection(fresh)
        try await waitUntil(timeout: .seconds(1)) { panel.presets.count == 2 && panel.values.value == 42 }
        XCTAssertEqual(panel.presets.last?.name, "After reconnect")
        XCTAssertFalse(receivedValues.contains(99), "Retired connection edits must never run")
    }

    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for the agent")
                throw NSError(domain: "AgentQueueTests", code: 1)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testRestartOnDifferentPortDoesNotLeaveReconnectLoopBehind() async throws {
        let other = FakeInspector()
        try await other.start()
        defer { other.stop() }

        DialKitAgent.shared.start(appName: "Test", port: inspector.port)
        try await inspector.waitForAccepts(1)

        DialKitAgent.shared.start(appName: "Test", port: other.port)
        try await other.waitForAccepts(1)
        try await Task.sleep(for: .seconds(2.5))

        XCTAssertEqual(inspector.acceptCount, 1)
        XCTAssertEqual(other.acceptCount, 1)
    }
}

/// Minimal stand-in for the Mac inspector: accepts connections on an ephemeral
/// loopback port, records hello messages, and can drop the current connection.
private final class FakeInspector: @unchecked Sendable {
    private let queue = DispatchQueue(label: "FakeInspector")
    private let lock = NSLock()
    private var listener: NWListener?
    private var credential: DialKitSessionKey.Publication?
    private var connections: [NWConnection] = []
    private var buffers: [ObjectIdentifier: Data] = [:]
    private var _acceptCount = 0
    private var _helloAppNames: [String] = []

    private(set) var port: UInt16 = 0

    var acceptCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _acceptCount
    }

    var helloAppNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _helloAppNames
    }

    func start(port requestedPort: UInt16? = nil, mismatchedKey: Bool = false) async throws {
        let key = DialKitSessionKey()
        let parameters = (mismatchedKey ? DialKitSessionKey() : key).parameters()
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: requestedPort.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener

        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    self?.port = listener.port?.rawValue ?? 0
                    do {
                        self?.credential = try key.publish(port: listener.port!.rawValue)
                        continuation.resume()
                    } catch { continuation.resume(throwing: error) }
                case let .failed(error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        credential = nil
        listener?.cancel()
        listener = nil
        lock.lock()
        let open = connections
        connections.removeAll()
        lock.unlock()
        open.forEach { $0.cancel() }
    }

    func dropCurrentConnection() {
        lock.lock()
        let current = connections.popLast()
        lock.unlock()
        current?.cancel()
    }

    func sendToCurrentConnection(_ data: Data) {
        lock.lock()
        let current = connections.last
        lock.unlock()
        current?.send(content: data, completion: .contentProcessed { _ in })
    }

    func waitForAccepts(_ count: Int, timeout: TimeInterval = 3) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while acceptCount < count {
            if Date() > deadline {
                struct Timeout: Error, CustomStringConvertible {
                    let description: String
                }
                throw Timeout(description: "Timed out waiting for \(count) accepted connection(s); got \(acceptCount)")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        _acceptCount += 1
        connections.append(connection)
        lock.unlock()

        connection.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.receive(on: connection)
            }
        }
        connection.start(queue: queue)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.lock.lock()
                var buffer = self.buffers[ObjectIdentifier(connection)] ?? Data()
                buffer.append(data)
                if let messages = try? DialKitWireCodec.decodeAvailableMessages(from: &buffer, as: DialKitAgentMessage.self) {
                    for case let .hello(snapshot) in messages {
                        self._helloAppNames.append(snapshot.appName)
                    }
                }
                self.buffers[ObjectIdentifier(connection)] = buffer
                self.lock.unlock()
            }
            guard error == nil, !isComplete else { return }
            self.receive(on: connection)
        }
    }
}
