import XCTest
@testable import DialkitmacOSProtocol

final class DialKitProtocolTests: XCTestCase {
    func testPreviewMetadataRoundTripsAndLegacySnapshotStillDecodes() throws {
        var snapshot = DialKitSessionSnapshot(appName: "Preview", panels: [])
        let legacyData = try JSONEncoder().encode(snapshot)
        XCTAssertNil(try JSONDecoder().decode(DialKitSessionSnapshot.self, from: legacyData).previewSession)
        snapshot.previewSession = .init(appID: "test.app", startedAt: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(try JSONDecoder().decode(DialKitSessionSnapshot.self, from: JSONEncoder().encode(snapshot)), snapshot)
    }

    func testSliderNumericMetadataRoundTripsAndOldSnapshotsStillDecode() throws {
        for numericType in [DialKitSliderValueType.float, .double] {
            let control = DialKitControlSnapshot(path: "value", label: "Value",
                kind: .slider(value: 0.3, lowerBound: 0, upperBound: 1, step: 0, unit: nil), numericType: numericType)
            let panel = DialKitPanelSnapshot(id: UUID(), name: "Numeric", controls: [control],
                presets: [], activePresetID: nil, nextPresetName: "Version 2")
            let message = DialKitAgentMessage.snapshot(.init(appName: "Test", panels: [panel]))
            var buffer = try DialKitWireCodec.encode(message)
            XCTAssertEqual(try DialKitWireCodec.decodeAvailableMessages(from: &buffer, as: DialKitAgentMessage.self), [message])
        }
        // A control from an older agent has no numericType key at all.
        let control = DialKitControlSnapshot(path: "value", label: "Value",
            kind: .slider(value: 0.3, lowerBound: 0, upperBound: 1, step: 0, unit: nil))
        let encoded = try JSONEncoder().encode(control)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("numericType"))
        XCTAssertNil(try JSONDecoder().decode(DialKitControlSnapshot.self, from: encoded).numericType)
    }

    func testMalformedFramesPreserveValidNeighboursAndPartialTail() throws {
        let first = DialKitInspectorMessage.requestSnapshot
        let second = DialKitInspectorMessage.setControlValue(panelID: UUID(), path: "opacity", value: .number(0.4))
        let third = DialKitInspectorMessage.clearActivePreset(panelID: UUID())
        var buffer = try DialKitWireCodec.encode(first)
        buffer.append(Data("invalid-json\n".utf8))
        buffer.append(try DialKitWireCodec.encode(second))
        buffer.append(Data("{}\n\n".utf8))
        let partial = try DialKitWireCodec.encode(third).dropLast()
        buffer.append(partial)
        var errors: [Error] = []
        let decoded = try DialKitWireCodec.decodeAvailableMessages(
            from: &buffer, as: DialKitInspectorMessage.self,
            onDecodingError: { errors.append($0) }
        )
        XCTAssertEqual(decoded, [first, second])
        XCTAssertEqual(errors.count, 2)
        XCTAssertEqual(buffer, Data(partial))
        buffer.append(10)
        XCTAssertEqual(try DialKitWireCodec.decodeAvailableMessages(from: &buffer, as: DialKitInspectorMessage.self), [third])
        XCTAssertTrue(buffer.isEmpty)
    }

    func testMalformedFirstFrameDoesNotBlockFollowingSnapshot() throws {
        let snapshot = DialKitAgentMessage.hello(.init(appName: "Test", panels: []))
        var buffer = Data("bad-frame\n".utf8)
        buffer.append(try DialKitWireCodec.encode(snapshot))
        XCTAssertEqual(try DialKitWireCodec.decodeAvailableMessages(from: &buffer, as: DialKitAgentMessage.self), [snapshot])
        XCTAssertTrue(buffer.isEmpty)
    }

    func testWireCodecDecodesCompleteLinesAndKeepsPartialMessageBuffered() throws {
        let first = DialKitInspectorMessage.requestSnapshot
        let second = DialKitInspectorMessage.setControlValue(
            panelID: UUID(),
            path: "opacity",
            value: .number(0.42)
        )

        var firstData = try DialKitWireCodec.encode(first)
        let secondData = try DialKitWireCodec.encode(second)
        firstData.append(secondData.dropLast())

        var buffer = firstData
        let decoded = try DialKitWireCodec.decodeAvailableMessages(
            from: &buffer,
            as: DialKitInspectorMessage.self
        )

        XCTAssertEqual(decoded, [first])
        XCTAssertFalse(buffer.isEmpty)

        buffer.append(10)

        let remaining = try DialKitWireCodec.decodeAvailableMessages(
            from: &buffer,
            as: DialKitInspectorMessage.self
        )

        XCTAssertEqual(remaining, [second])
        XCTAssertTrue(buffer.isEmpty)
    }
}

final class DialKitSourceSaveProtocolTests: XCTestCase {
    func testSaveMessagesRoundTrip() throws {
        let edit = DialKitSourceEdit(key: "spring", old: .object(["time": .object(["duration": .number(0.3)])]),
                                     new: .object(["time": .object(["duration": .number(0.5)])]))
        let inspector: [DialKitInspectorMessage] = [
            .requestSourceEdits(panelID: UUID(), requestID: UUID()),
            .markSourceSaved(panelID: UUID(), edits: [edit]),
            .requestKeyedCopyInstruction(panelID: UUID(), requestID: UUID(), keys: ["a", "b"])
        ]
        for message in inspector {
            var buffer = try DialKitWireCodec.encode(message)
            XCTAssertEqual(try DialKitWireCodec.decodeAvailableMessages(from: &buffer, as: DialKitInspectorMessage.self), [message])
        }
        let agent: [DialKitAgentMessage] = [
            .sourceEdits(requestID: UUID(), edits: [edit, DialKitSourceEdit(key: "on", old: .bool(true), new: .bool(false))]),
            .sourceEditsFailed(requestID: UUID(), reason: "gone")
        ]
        for message in agent {
            var buffer = try DialKitWireCodec.encode(message)
            XCTAssertEqual(try DialKitWireCodec.decodeAvailableMessages(from: &buffer, as: DialKitAgentMessage.self), [message])
        }
    }

    func testPanelsWithoutSaveDetailsStillDecode() throws {
        var panel = DialKitPanelSnapshot(id: UUID(), name: "Old", controls: [], presets: [],
                                         activePresetID: nil, nextPresetName: "V2")
        XCTAssertNil(try JSONDecoder().decode(DialKitPanelSnapshot.self, from: JSONEncoder().encode(panel)).sourceSite)
        panel.sourceSite = DialKitSourceSite(file: "/tmp/Card.swift", line: 12, modelType: "App.CardModel")
        panel.hasSourceChanges = true
        XCTAssertEqual(try JSONDecoder().decode(DialKitPanelSnapshot.self, from: JSONEncoder().encode(panel)), panel)
    }

    func testEditsListOnlyChangedKeys() {
        struct Model: Codable { var a = 1.0; var b = "x"; var c = true }
        var changed = Model()
        changed.b = "y"
        XCTAssertEqual(dialKitSourceEdits(values: changed, defaults: Model()),
                       [DialKitSourceEdit(key: "b", old: .string("x"), new: .string("y"))])
    }
}
