import AppKit
import SwiftUI
import XCTest
import DialkitmacOSVersionUI
@testable import DialkitmacOSCore
@testable import DialkitmacOSAgent
@testable import DialkitmacOSApp

@MainActor
final class VersionPresentationTests: XCTestCase {
    func testGridBreakpointsAndCameraFillTheViewport() {
        XCTAssertEqual(VersionStyle.columns(width: 679, count: 20), 1)
        XCTAssertEqual(VersionStyle.columns(width: 680, count: 20), 2)
        XCTAssertEqual(VersionStyle.columns(width: 1100, count: 20), 3)
        XCTAssertEqual(VersionStyle.columns(width: 1400, count: 2), 2)
        let viewport = CGSize(width: 900, height: 560)
        let card = CGRect(x: 54, y: 72, width: 382, height: 382.0 * 560.0 / 900.0)
        let zoom = VersionStyle.zoom(frame: card, viewport: viewport)
        XCTAssertEqual(card.minX * zoom.scale + zoom.offset.width, 0, accuracy: 0.001)
        XCTAssertEqual(card.minY * zoom.scale + zoom.offset.height, 0, accuracy: 0.001)
        XCTAssertEqual(card.width * zoom.scale, viewport.width, accuracy: 0.001)
        XCTAssertEqual(card.height * zoom.scale, viewport.height, accuracy: 0.001)
        XCTAssertEqual(VersionStyle.progress(at: 0), 0)
        XCTAssertEqual(VersionStyle.progress(at: VersionStyle.duration), 1)
        XCTAssertGreaterThan(VersionStyle.progress(at: VersionStyle.duration * 0.648), 1)
    }

    func testOverviewRejectsRepeatedAndUnknownSelections() {
        var selections: [String] = []
        let model = VersionOverviewModel(items: [.init(id: "base", name: "V1", image: nil), .init(id: "saved", name: "V2", image: nil)],
            activeID: "base", dark: true, onSelect: { selections.append($0) }, onRename: { _, _ in }, onClose: {})
        model.select("unknown")
        XCTAssertNil(model.destination)
        model.select("saved")
        model.dismiss()
        XCTAssertEqual(selections, ["saved"])
        XCTAssertEqual(model.destination, "saved")
    }

    func testRemoteOverviewLoadsFromInspectorAndClosesOnDisconnect() async throws {
        struct Model: Codable, Equatable { var value = 1.0 }
        let panel = DialPanelState(name: "Overview", initial: Model(), controls: [])
        panel.savePreset(named: "V2")
        panel.values.value = 2
        panel.clearActivePreset()
        let saved = try XCTUnwrap(panel.presets.first?.id)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 560),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Text("Overview test"))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let service = DialKitInspectorService(port: nil)
        try await wait { service.listeningPort != nil }
        let agent = DialKitAgent(previewAppID: nil)
        agent.versionThumbnailProvider = { nil }
        defer { agent.stop() }
        agent.start(appName: "Overview test", port: try XCTUnwrap(service.listeningPort))
        try await wait { service.snapshot?.panels.contains { $0.id == panel.id } == true }
        panel.values.value = 3
        XCTAssertTrue(panel.hasEdits)
        service.setVersionOverview(panelID: panel.id, isPresented: true, dark: true)
        try await wait { agent.versionOverviewIsPresented }
        XCTAssertFalse(panel.hasEdits, "Opening the overview keeps the edits shown on the active card")
        service.loadPreset(panelID: panel.id, presetID: saved)
        try await wait { panel.values.value == 2 && !agent.versionOverviewIsPresented }
        try await wait { service.versionOverviewPanelID == nil }
        service.setVersionOverview(panelID: panel.id, isPresented: true, dark: true)
        try await wait { agent.versionOverviewIsPresented }
        agent.stop()
        XCTAssertFalse(agent.versionOverviewIsPresented)
        try await wait { service.versionOverviewPanelID == nil }
    }

    func testOtherPanelCanSaveWhileFirstPanelOverviewIsOpen() async throws {
        struct Model: Codable, Equatable { var value = 10.0 }
        let first = DialPanelState(name: "First", initial: Model(), controls: [])
        let second = DialPanelState(name: "Second", initial: Model(), controls: [])
        first.savePreset(named: "V2")
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Text("Two panels"))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let service = DialKitInspectorService(port: nil)
        try await wait { service.listeningPort != nil }
        let agent = DialKitAgent(previewAppID: nil)
        agent.versionThumbnailProvider = { Data([1]) }
        defer { agent.stop() }
        agent.start(appName: "Two panels", port: try XCTUnwrap(service.listeningPort))
        try await wait { service.snapshot?.panels.count == 2 }
        service.setVersionOverview(panelID: first.id, isPresented: true, dark: true)
        try await wait { agent.versionOverviewIsPresented && service.versionOverviewPanelID == first.id }

        // Saving the panel in overview stays blocked; the other panel is editable.
        service.savePreset(panelID: first.id, name: "Blocked")
        service.savePreset(panelID: second.id, name: "Other panel version")
        try await wait { second.presets.count == 1 }
        let saved = try XCTUnwrap(second.activePresetID)
        try await wait { service.thumbnail(panelID: second.id, presetID: saved) == Data([1]) }
        XCTAssertEqual(second.presets.first?.name, "Other panel version")
        XCTAssertEqual(second.presets.first?.values.value, 10)
        XCTAssertEqual(first.presets.count, 1)
        XCTAssertTrue(agent.versionOverviewIsPresented)
        XCTAssertEqual(service.versionOverviewPanelID, first.id)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<250 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for overview")
        throw NSError(domain: "OverviewTest", code: 1)
    }
}
