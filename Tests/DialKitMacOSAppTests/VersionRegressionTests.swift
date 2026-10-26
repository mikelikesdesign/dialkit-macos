import AppKit
import SwiftUI
import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSCore
@testable import DialkitmacOSAgent
@testable import DialkitmacOSApp

@MainActor
final class VersionRegressionTests: XCTestCase {
    func testLargeModelConnectsAndCopiesOnlyOnRequest() async throws {
        struct Model: Codable, Equatable {
            var amount = 10.0
            var asset = String(repeating: "🌟", count: 300_000)
        }
        let panel = DialPanelState(name: "Large model", initial: Model(), controls: [
            .slider("amount", keyPath: \.amount, range: 0...100)
        ])
        let service = DialKitInspectorService(port: nil)
        try await wait { service.listeningPort != nil }
        let agent = DialKitAgent(previewAppID: nil)
        agent.versionThumbnailProvider = { nil }
        defer { agent.stop() }
        agent.start(appName: "Large model", port: try XCTUnwrap(service.listeningPort))
        try await wait { service.snapshot?.panels.contains { $0.id == panel.id } == true }
        let remote = try XCTUnwrap(service.snapshot?.panels.first { $0.id == panel.id })
        XCTAssertNil(remote.copyInstructionText)
        // Copy follows both the pending version switch and its edit.
        service.savePreset(panelID: panel.id, name: "Saved")
        service.setControlValue(panelID: panel.id, path: "amount", value: .number(42))
        let text = try await service.requestCopyInstruction(for: remote)
        XCTAssertEqual(panel.values.amount, 42)
        XCTAssertEqual(text, panel.copyInstructionText())
        XCTAssertGreaterThan(text.utf8.count, DialKitWireCodec.maximumFrameBytes)
        XCTAssertNotNil(service.snapshot)
        service.clearActivePreset(panelID: panel.id)
        service.setControlValue(panelID: panel.id, path: "amount", value: .number(15))
        let baseText = try await service.requestCopyInstruction(for: remote)
        XCTAssertEqual(panel.values.amount, 15)
        XCTAssertEqual(panel.presets.first?.values.amount, 42)
        XCTAssertEqual(baseText, panel.copyInstructionText())
    }

    func testLargeUnexposedModelStillFitsSnapshot() throws {
        struct Model: Codable, Equatable {
            var value = 10.0
            var asset = String(repeating: "x", count: 1024 * 1024)
        }
        let state = DialPanelState(name: "Large", initial: Model(), controls: [
            .slider("value", keyPath: \.value, range: 0...100)
        ])
        let snapshot = DialStore.shared.remoteSnapshot(appName: "Review")
        XCTAssertNoThrow(try DialKitWireCodec.encode(DialKitAgentMessage.hello(snapshot)))
        XCTAssertNil(snapshot.panels.first { $0.id == state.id }?.copyInstructionText)
        XCTAssertLessThan(try DialKitWireCodec.encode(DialKitAgentMessage.hello(snapshot)).count, 1024)
        withExtendedLifetime(state) {}
    }

    func testEditAfterVersionSwitchTargetsIncomingVersion() async throws {
        struct Model: Codable, Equatable { var amount = 10.0 }
        let panel = DialPanelState(name: "Ordering", initial: Model(), controls: [
            .slider("amount", keyPath: \.amount, range: 0...100)
        ])
        panel.savePreset(named: "Saved")
        panel.values.amount = 20
        let saved = try XCTUnwrap(panel.activePresetID)
        panel.clearActivePreset()
        let service = DialKitInspectorService(port: nil)
        try await wait { service.listeningPort != nil }
        let agent = DialKitAgent(previewAppID: nil)
        agent.versionThumbnailProvider = { Data([1]) }
        defer { agent.stop() }
        agent.start(appName: "Review", port: try XCTUnwrap(service.listeningPort))
        try await wait { service.thumbnail(panelID: panel.id, presetID: nil) != nil }
        service.loadPreset(panelID: panel.id, presetID: saved)
        service.setControlValue(panelID: panel.id, path: "amount", value: .number(99))
        try await wait { panel.activePresetID == saved && panel.values.amount == 99 }
        XCTAssertEqual(panel.values.amount, 99, "Edit sent after selection should affect selected version")
        panel.clearActivePreset()
        XCTAssertEqual(panel.values.amount, 10, "Outgoing base should retain its original value")
    }

    func testUndoDoesNotRestoreAnotherVersionsText() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = GrowingTextScrollView(frame: NSRect(x: 20, y: 20, width: 220, height: 90))
        try XCTUnwrap(window.contentView).addSubview(scroll)
        scroll.layout()
        scroll.editor.string = "Version A"
        XCTAssertTrue(window.makeFirstResponder(scroll.editor))
        scroll.editor.setSelectedRange(NSRange(location: 0, length: scroll.editor.string.utf16.count))
        scroll.editor.insertText("Edited A", replacementRange: scroll.editor.selectedRange())
        scroll.editor.breakUndoCoalescing()
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertTrue(try XCTUnwrap(scroll.editor.undoManager).canUndo)
        scroll.editor.synchronizeText("Version B")
        XCTAssertTrue(window.makeFirstResponder(scroll.editor))
        let undo = try XCTUnwrap(scroll.editor.undoManager)
        XCTAssertFalse(undo.canUndo)
        if undo.canUndo { undo.undo() }
        XCTAssertEqual(scroll.editor.string, "Version B", "Undo must not replay edits from another version")
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<250 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "Review", code: 1)
    }
}
