import XCTest
@testable import DialkitmacOSCore

@MainActor
final class DialKitVersionTests: XCTestCase {
    struct Model: Codable, Equatable { var amount = 10.0 }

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
