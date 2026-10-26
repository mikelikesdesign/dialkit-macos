import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSCore
@testable import DialkitmacOSAgent
@testable import DialkitmacOSApp

@MainActor
final class DialKitVersionGalleryTests: XCTestCase {
    struct Model: Codable, Equatable { var amount = 10.0 }

    func testRemoteSaveCaptureRenameSwitchDeleteAndReconnect() async throws {
        let panel = DialPanelState(name: "Gallery", initial: Model(), controls: [
            .slider("amount", keyPath: \.amount, range: 0...100)
        ])
        let service = DialKitInspectorService(port: nil)
        try await waitUntil { service.listeningPort != nil }
        let port = try XCTUnwrap(service.listeningPort)
        let agent = DialKitAgent(previewAppID: nil)
        agent.versionThumbnailProvider = { Data([UInt8(panel.values.amount)]) }
        defer { agent.stop() }
        agent.start(appName: "Gallery Test", port: port)
        try await waitUntil { service.thumbnail(panelID: panel.id, presetID: nil) == Data([10]) }
        service.savePreset(panelID: panel.id, name: "")
        service.savePreset(panelID: panel.id, name: "")
        try await waitUntil { service.snapshot?.panels.first?.presets.count == 2 }
        XCTAssertEqual(panel.presets.map(\.name), ["V2", "V3"])
        let id = try XCTUnwrap(panel.activePresetID)
        try await waitUntil { service.thumbnail(panelID: panel.id, presetID: id) == Data([10]) }
        service.setControlValue(panelID: panel.id, path: "amount", value: .number(80))
        try await waitUntil { panel.values.amount == 80 }
        service.clearActivePreset(panelID: panel.id)
        try await waitUntil { panel.activePresetID == nil }
        XCTAssertEqual(panel.values.amount, 10)
        try await waitUntil { service.thumbnail(panelID: panel.id, presetID: id) == Data([80]) }
        service.renameVersion(panelID: panel.id, presetID: nil, name: "Original")
        service.renameVersion(panelID: panel.id, presetID: id, name: "Large")
        try await waitUntil { service.snapshot?.panels.first?.baseVersionName == "Original" && panel.presets.last?.name == "Large" }
        service.loadPreset(panelID: panel.id, presetID: id)
        try await waitUntil { panel.values.amount == 80 }
        agent.stop()
        try await waitUntil { service.snapshot == nil }
        agent.start(appName: "Gallery Test", port: port)
        try await waitUntil { service.thumbnail(panelID: panel.id, presetID: id) == Data([80]) }
        service.deletePreset(panelID: panel.id, presetID: id)
        try await waitUntil { service.snapshot?.panels.first?.presets.count == 1 }
        XCTAssertNil(service.thumbnail(panelID: panel.id, presetID: id))
        XCTAssertEqual(panel.values.amount, 10)
    }

    func testSeparateThumbnailFramesKeepLargeGalleryUnderWireLimit() throws {
        let panelID = UUID()
        let image = Data(repeating: 1, count: 200 * 1024)
        let messages = (0..<12).map { _ in DialKitAgentMessage.versionThumbnail(panelID: panelID, presetID: UUID(), data: image) }
        var buffer = try messages.reduce(into: Data()) { $0.append(try DialKitWireCodec.encode($1)) }
        XCTAssertGreaterThan(buffer.count, DialKitWireCodec.maximumFrameBytes)
        XCTAssertEqual(try DialKitWireCodec.decodeAvailableMessages(from: &buffer, as: DialKitAgentMessage.self), messages)
        XCTAssertTrue(buffer.isEmpty)
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<250 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for version state")
        throw NSError(domain: "VersionTests", code: 1)
    }
}
