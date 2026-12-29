import Network
import XCTest
import DialkitmacOSAgent
import DialkitmacOSProtocol
@testable import DialkitmacOSApp

@MainActor
final class DialKitAuthenticationTests: XCTestCase {
    func testRejectsLegacyAndUnrelatedClientsBeforeAcceptingAuthenticatedApp() async throws {
        for parameters in [NWParameters.tcp, DialKitSessionKey().parameters()] {
            let service = DialKitInspectorService(port: nil)
            try await waitUntil { service.listeningPort != nil }
            let port = try XCTUnwrap(service.listeningPort)
            let peer = NWConnection(host: "127.0.0.1", port: try XCTUnwrap(NWEndpoint.Port(rawValue: port)), using: parameters)
            defer { peer.cancel() }
            peer.start(queue: DispatchQueue(label: "DialKitAuthTest"))
            let message = DialKitAgentMessage.hello(.init(appName: "Unverified", panels: []))
            peer.send(content: try DialKitWireCodec.encode(message), completion: .contentProcessed { _ in })
            try await waitUntil { service.lastLog?.contains("authenticate") == true }
            XCTAssertNil(service.snapshot)
            XCTAssertFalse(service.status.hasPrefix("Connected"))
            #if DEBUG
            DialKitAgent.shared.start(appName: "Verified", host: "localhost", port: port)
            try await waitUntil { service.snapshot?.appName == "Verified" }
            DialKitAgent.shared.stop()
            #endif
        }
    }

    #if DEBUG
    func testNonlocalHostStopsAnExistingSession() async throws {
        let service = DialKitInspectorService(port: nil)
        try await waitUntil { service.listeningPort != nil }
        let port = try XCTUnwrap(service.listeningPort)
        defer { DialKitAgent.shared.stop() }
        DialKitAgent.shared.start(appName: "Verified", host: "localhost", port: port)
        try await waitUntil { service.snapshot?.appName == "Verified" }
        DialKitAgent.shared.start(host: "example.invalid", port: port)
        try await waitUntil { service.snapshot == nil }
    }
    #endif

    func testListenerOnlyPublishesAfterBindingAndRotatesOnRestart() async throws {
        var owner: DialKitInspectorService? = DialKitInspectorService(port: nil)
        try await waitUntil { owner?.listeningPort != nil }
        let port = try XCTUnwrap(owner?.listeningPort)
        let first = try DialKitSessionKey(port: port)
        let next = DialKitInspectorService(port: port)
        try await waitUntil { next.status.contains("already running") }
        let client = NWConnection(host: "127.0.0.1", port: try XCTUnwrap(NWEndpoint.Port(rawValue: port)),
                                  using: try DialKitSessionKey(port: port).parameters())
        client.start(queue: DispatchQueue(label: "DialKitAuthTest"))
        try await waitUntil { owner?.status == "Connected" }
        client.cancel()
        try await waitUntil { owner?.status == "Waiting for app" }
        owner = nil
        XCTAssertThrowsError(try DialKitSessionKey(port: port))
        try await Task.sleep(for: .milliseconds(150))
        next.requestSnapshot()
        try await waitUntil { next.listeningPort == port }
        let stale = NWConnection(host: "127.0.0.1", port: try XCTUnwrap(NWEndpoint.Port(rawValue: port)), using: first.parameters())
        defer { stale.cancel() }
        stale.start(queue: DispatchQueue(label: "DialKitAuthTest"))
        try await waitUntil { next.lastLog?.contains("authenticate") == true }
        XCTAssertNil(next.snapshot)
    }

    #if !DEBUG
    func testReleaseStartIsInertEvenWithAValidInspector() async throws {
        let service = DialKitInspectorService(port: nil)
        try await waitUntil { service.listeningPort != nil }
        DialKitAgent.shared.start(port: try XCTUnwrap(service.listeningPort))
        defer { DialKitAgent.shared.stop() }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(service.snapshot)
        XCTAssertTrue(service.status.hasPrefix("Listening"))
    }
    #endif

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() {
            if ContinuousClock.now > deadline { throw NSError(domain: "Authentication timeout", code: 1) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
