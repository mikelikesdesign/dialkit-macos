import Network
import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSApp

@MainActor
final class CopyTransferLifecycleTests: XCTestCase {
    func testCopyIgnoresUnsolicitedResponsesAndRejectsMalformedSequence() async throws {
        let (service, peer, panel) = try await connect()
        defer { peer.connection.cancel() }
        let copying = Task { try await service.requestCopyInstruction(for: panel) }
        try await wait { peer.requestIDs.count == 1 }
        let id = try XCTUnwrap(peer.requestIDs.last)
        // Another request's final chunk must never become the copied value.
        try peer.send(.copyInstructionChunk(requestID: UUID(), index: 0, data: Data("wrong".utf8), isLast: true))
        try peer.send(.copyInstructionChunk(requestID: id, index: 0, data: Data("correct".utf8), isLast: true))
        let result = try await copying.value
        XCTAssertEqual(result, "correct")

        let malformed = Task { try await service.requestCopyInstruction(for: panel) }
        try await wait { peer.requestIDs.count == 2 }
        try peer.send(.copyInstructionChunk(requestID: try XCTUnwrap(peer.requestIDs.last), index: 1,
                                           data: Data([65]), isLast: true))
        do { _ = try await malformed.value; XCTFail("Malformed response must fail") }
        catch DialKitCopyTransferError.invalidTransfer {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertNotNil(service.snapshot)
    }

    func testCopyTimeoutCancellationAndDisconnectCompleteRequests() async throws {
        let (service, peer, panel) = try await connect(timeout: .milliseconds(200))
        defer { peer.connection.cancel() }
        do { _ = try await service.requestCopyInstruction(for: panel); XCTFail("Expected timeout") }
        catch DialKitCopyTransferError.timedOut {} catch { XCTFail("Unexpected error: \(error)") }

        let cancelled = Task { try await service.requestCopyInstruction(for: panel) }
        try await wait { peer.requestIDs.count == 2 }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }

        let disconnected = Task { try await service.requestCopyInstruction(for: panel) }
        try await wait { peer.requestIDs.count == 3 }
        peer.connection.cancel()
        do { _ = try await disconnected.value; XCTFail("Expected disconnect") }
        catch DialKitCopyTransferError.unavailable {} catch { XCTFail("Unexpected error: \(error)") }
    }

    private func connect(timeout: Duration = .seconds(2)) async throws -> (DialKitInspectorService, Peer, DialKitPanelSnapshot) {
        let service = DialKitInspectorService(port: nil, copyResponseTimeout: timeout)
        try await wait { service.listeningPort != nil }
        var panel = DialKitPanelSnapshot(id: UUID(), name: "Copy", controls: [], presets: [], activePresetID: nil, nextPresetName: "V2")
        panel.supportsCopyInstructionRequests = true
        let peer = try Peer(port: XCTUnwrap(service.listeningPort), panel: panel)
        try await wait { service.snapshot != nil }
        return (service, peer, panel)
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw DialKitCopyTransferError.timedOut
    }

    @MainActor
    private final class Peer {
        let connection: NWConnection
        var requestIDs: [UUID] = []
        private var buffer = Data()

        init(port: UInt16, panel: DialKitPanelSnapshot) throws {
            connection = NWConnection(host: "127.0.0.1", port: try XCTUnwrap(NWEndpoint.Port(rawValue: port)), using: try DialKitSessionKey(port: port).parameters())
            connection.start(queue: DispatchQueue(label: "Copy test peer"))
            try send(.hello(.init(appName: "Copy test", panels: [panel])))
            receive()
        }

        func send(_ message: DialKitAgentMessage) throws {
            connection.send(content: try DialKitWireCodec.encode(message), completion: .contentProcessed { _ in })
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
                Task { @MainActor [weak self] in
                    guard let self, error == nil, !complete else { return }
                    if let data { self.buffer.append(data) }
                    do {
                        let messages = try DialKitWireCodec.decodeAvailableMessages(from: &self.buffer, as: DialKitInspectorMessage.self)
                        for case let .requestCopyInstruction(_, id) in messages { self.requestIDs.append(id) }
                    } catch { XCTFail("Unexpected wire error: \(error)") }
                    self.receive()
                }
            }
        }
    }
}
