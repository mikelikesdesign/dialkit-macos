import XCTest
@testable import DialkitmacOSCore

@MainActor
final class DialKitVersionTests: XCTestCase {
    struct Model: Codable, Equatable { var amount = 10.0 }

    func testRestoredDraftCanStillBecomeItsOwnVersion() throws {
        let key = UUID().uuidString
        defer {
            UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key)
            UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key + ".thumbnails")
        }
        func makePanel() -> DialPanelState<Model> {
            DialPanelState(name: "Gallery", initial: Model(), controls: [], persistKey: key)
        }
        do {
            let panel = makePanel()
            panel.setThumbnail(Data([10]), for: nil)
            panel.values.amount = 20
        }
        let second: UUID
        do {
            let panel = makePanel()
            XCTAssertTrue(panel.hasEdits)
            panel.newVersion()
            second = try XCTUnwrap(panel.activePresetID)
            XCTAssertEqual(panel.thumbnail(for: nil), Data([10]))
            XCTAssertNil(panel.thumbnail(for: second))
            panel.setThumbnail(Data([20]), for: second)
            panel.values.amount = 30
        }
        let panel = makePanel()
        XCTAssertEqual(panel.activePresetID, second)
        XCTAssertTrue(panel.hasEdits)
        panel.newVersion()
        XCTAssertEqual(panel.presets.map(\.values.amount), [20, 30])
        XCTAssertEqual(panel.thumbnail(for: second), Data([20]))
        panel.clearActivePreset()
        XCTAssertEqual(panel.values.amount, 10)
    }

    func testDeletionSelectsPreviousVersionAndLeavesUnrelatedDraftIntact() throws {
        let panel = DialPanelState(name: "Gallery", initial: Model(), controls: [])
        for amount in [20.0, 30, 40] {
            panel.values.amount = amount
            panel.newVersion()
        }
        let ids = panel.presets.map(\.id)
        panel.loadPreset(id: ids[1])
        panel.values.amount = 35
        panel.deletePreset(id: ids[1])
        XCTAssertEqual(panel.activePresetID, ids[0])
        XCTAssertEqual(panel.values.amount, 20)
        XCTAssertFalse(panel.hasEdits)
        panel.values.amount = 25
        panel.deletePreset(id: ids[2])
        XCTAssertEqual(panel.activePresetID, ids[0])
        XCTAssertTrue(panel.hasEdits)
        panel.renameVersion(id: ids[0], name: "Version 12")
        panel.newVersion()
        XCTAssertEqual(panel.presets.map(\.name), ["Version 12", "V13"])
        XCTAssertEqual(panel.presets.map(\.values.amount), [20, 25])
    }

    func testReselectingCurrentVersionDoesNotCommitDraftBeforeFork() throws {
        let panel = DialPanelState(name: "Gallery", initial: Model(), controls: [])
        panel.setThumbnail(Data([10]), for: nil)
        panel.values.amount = 20
        panel.setThumbnail(Data([20]), for: nil)
        panel.clearActivePreset()
        XCTAssertTrue(panel.hasEdits)
        panel.newVersion()
        let second = try XCTUnwrap(panel.activePresetID)
        XCTAssertEqual(panel.thumbnail(for: nil), Data([10]))

        panel.values.amount = 30
        panel.setThumbnail(Data([30]), for: second)
        panel.loadPreset(id: second)
        XCTAssertTrue(panel.hasEdits)
        panel.newVersion()
        XCTAssertEqual(panel.presets.map(\.values.amount), [20, 30])
        XCTAssertEqual(panel.thumbnail(for: second), Data([20]))
        XCTAssertEqual(panel.thumbnail(for: panel.activePresetID), Data([30]))
        panel.clearActivePreset()
        XCTAssertEqual(panel.values.amount, 10)
    }

    func testPersistedVersionsRestoreValuesNamesSelectionAndThumbnails() throws {
        let key = UUID().uuidString
        defer {
            UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key)
            UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key + ".thumbnails")
        }
        func makePanel() -> DialPanelState<Model> {
            DialPanelState(name: "Test", initial: Model(), controls: [
                .slider("amount", keyPath: \.amount, range: 0...100)
            ], persistKey: key)
        }
        var panel: DialPanelState<Model>? = makePanel()
        panel!.values.amount = 20
        panel!.renameVersion(id: nil, name: "  Original  ")
        panel!.setThumbnail(Data([1, 2]), for: nil)
        panel!.savePreset(named: "")
        let id = try XCTUnwrap(panel!.activePresetID)
        panel!.values.amount = 80
        panel!.renameVersion(id: id, name: "Warm")
        panel!.setThumbnail(Data([3, 4]), for: id)
        panel = nil
        let restored = makePanel()
        XCTAssertEqual(restored.values.amount, 80)
        XCTAssertEqual(restored.baseVersionName, "Original")
        XCTAssertEqual(restored.activePresetID, id)
        XCTAssertEqual(restored.presets.first?.name, "Warm")
        XCTAssertEqual(restored.thumbnail(for: id), Data([3, 4]))
        restored.deletePreset(id: id)
        XCTAssertEqual(restored.values.amount, 20)
        XCTAssertNil(restored.thumbnail(for: id))
        let again = makePanel()
        XCTAssertTrue(again.presets.isEmpty)
        XCTAssertNil(again.activePresetID)
        XCTAssertEqual(again.values.amount, 20)
        XCTAssertEqual(again.thumbnail(for: nil), Data([1, 2]))
    }

    func testBlankRenamesUnknownIDsAndOversizedImagesDoNotChangeVersions() {
        let panel = DialPanelState(name: "Test", initial: Model(), controls: [])
        panel.renameVersion(id: nil, name: "\n ")
        panel.renameVersion(id: UUID(), name: "Unknown")
        panel.setThumbnail(Data(repeating: 0, count: 256 * 1024 + 1), for: nil)
        XCTAssertEqual(panel.baseVersionName, "V1")
        XCTAssertTrue(panel.presets.isEmpty)
        XCTAssertNil(panel.thumbnail(for: nil))
        panel.renameVersion(id: nil, name: "Version 2")
        panel.savePreset(named: "")
        XCTAssertEqual(panel.presets.first?.name, "V3")
    }

    func testPersistenceIsOptInAndCorruptArchiveFallsBackToInitialValues() {
        let key = UUID().uuidString
        UserDefaults.standard.set(Data("broken".utf8), forKey: "dialkit.versions." + key)
        defer { UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key) }
        let panel = DialPanelState(name: "Test", initial: Model(), controls: [], persistKey: key)
        XCTAssertEqual(panel.values.amount, 10)
        XCTAssertTrue(panel.presets.isEmpty)
        panel.values.amount = 40
        let ephemeral = DialPanelState(name: "Test", initial: Model(), controls: [])
        XCTAssertEqual(ephemeral.values.amount, 10)
    }
}
