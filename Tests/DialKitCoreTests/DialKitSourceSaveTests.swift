import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSCore

@MainActor
final class DialKitSourceSaveTests: XCTestCase {
    struct Model: Codable, Equatable {
        var radius = 24.0
        var title = "Card"
        var spring: DialSpring = .time(duration: 0.3, bounce: 0.2)
    }

    override func setUp() {
        super.setUp()
        DialStore.shared.resetForTesting()
    }

    func testRecordsWhereThePanelWasCreated() throws {
        let line = #line + 1
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        let site = try XCTUnwrap(state.sourceSite)
        XCTAssertEqual(site.file, #filePath)
        XCTAssertEqual(site.line, line)
        XCTAssertTrue(site.modelType.hasSuffix("DialKitSourceSaveTests.Model"), site.modelType)
    }

    func testRelativeSourcePathsDoNotOfferSave() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [], sourceFile: "App/Card.swift")
        XCTAssertNil(state.sourceSite)
        XCTAssertNil(DialStore.shared.remoteSnapshot(appName: "Test").panels.first?.sourceSite)
    }

    func testEditsListOnlyChangedTopLevelValues() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        XCTAssertTrue(state.sourceEdits().isEmpty)

        state.values.radius = 18
        state.values.spring = .time(duration: 0.5, bounce: 0.1)
        let edits = state.sourceEdits()
        XCTAssertEqual(edits.map(\.key), ["radius", "spring"])
        XCTAssertEqual(edits.first?.old, .number(24))
        XCTAssertEqual(edits.first?.new, .number(18))
    }

    func testSavedValuesStopCountingAsChanges() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        state.values.radius = 18
        state.values.title = "New"

        let edits = state.sourceEdits()
        state.markSourceSaved(edits.filter { $0.key == "radius" })
        XCTAssertEqual(state.sourceEdits().map(\.key), ["title"])

        state.markSourceSaved(state.sourceEdits())
        XCTAssertTrue(state.sourceEdits().isEmpty)
        XCTAssertFalse(state.hasSourceChanges)
    }

    func testAnEditDuringASaveStaysUnsaved() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        state.values.radius = 18
        let sent = state.sourceEdits()
        state.values.radius = 22
        state.markSourceSaved(sent)
        XCTAssertEqual(state.sourceEdits().first?.old, .number(18))
        XCTAssertEqual(state.sourceEdits().first?.new, .number(22))
        state.newVersion()
        state.clearActivePreset()
        XCTAssertEqual(state.values.radius, 18)
        XCTAssertEqual(state.presets.first?.values.radius, 22)
    }

    func testPartialSaveAdvancesOnlyWrittenFieldsOfSelectedVersion() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        state.newVersion()
        state.values.radius = 18
        state.values.title = "Draft"
        state.markSourceSaved(state.sourceEdits().filter { $0.key == "radius" })
        XCTAssertTrue(state.hasEdits)
        state.newVersion()
        XCTAssertEqual(state.presets.map(\.values.title), ["Card", "Draft"])
        XCTAssertEqual(state.presets.map(\.values.radius), [18, 18])
        state.clearActivePreset()
        XCTAssertEqual(state.values.radius, 24)
    }

    func testLateSaveDoesNotChangeAnotherVersionsBaseline() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        state.newVersion()
        state.values.radius = 18
        let edits = state.sourceEdits().map(\.withoutImageData)
        state.clearActivePreset()
        state.values.radius = 32
        state.markSourceSaved(edits)
        XCTAssertEqual(state.sourceEdits().first?.old, .number(18))
        state.newVersion()
        state.clearActivePreset()
        XCTAssertEqual(state.values.radius, 24)
        XCTAssertEqual(state.presets.map(\.values.radius), [18, 32])
    }

    func testRepeatedConfigureKeepsSavedValues() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        state.values.radius = 18
        state.markSourceSaved(state.sourceEdits())
        state.configure(initial: Model(), controls: [])
        XCTAssertFalse(state.hasSourceChanges)
    }

    func testLegacyNumericArchiveRetainsSavesAndLearnsPathLiteral() throws {
        struct Drawing: Codable, Equatable {
            var radius = 0.34
            var path = ""
        }
        let key = UUID().uuidString
        let storage = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { storage.removePersistentDomain(forName: key) }
        let controls: [DialControl<Drawing>] = [
            .slider("radius", keyPath: \.radius, range: 0...1, step: 0.1),
            .path("path", keyPath: \.path)
        ]
        let path = DialPath.standard().svg
        let defaults = Drawing(radius: 0.3, path: path)
        let saved = Drawing(radius: 0.6, path: path)
        let archive: [String: Any] = [
            "defaults": ["radius": defaults.radius, "path": path],
            "base": ["radius": saved.radius, "path": path],
            "savedDefaults": ["radius": saved.radius, "path": path],
            "baseName": "V1", "presets": [],
            "sourceNumbers": ["declared": [["radius"], 0.34] as [Any], "written": [["radius"]]] as [String: Any]
        ]
        storage.set(try JSONSerialization.data(withJSONObject: archive), forKey: "dialkit.versions." + key)
        let panel = DialPanelState(name: "Drawing", initial: Drawing(), controls: controls, persistKey: key, storage: storage)
        XCTAssertEqual(panel.values, saved)
        XCTAssertFalse(panel.hasSourceChanges)
        panel.setValue("radius", 0.8)
        panel.setValue("path", "M 0 0 C 1 2 3 4 5 6")
        let edits = Dictionary(uniqueKeysWithValues: panel.sourceEdits().map { ($0.key, $0.old) })
        XCTAssertEqual(edits["radius"], .number(0.6))
        XCTAssertEqual(edits["path"], .string(""))
    }

    func testRoundedLiteralTracksSavesAcrossConfigureAndRelaunch() throws {
        let key = UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key) }
        let controls: [DialControl<Model>] = [.slider("radius", keyPath: \.radius, range: 0...1, step: 0.1)]
        let initial = Model(radius: 0.34)
        func launch() -> DialPanelState<Model> {
            DialPanelState(name: "Card", initial: initial, controls: controls, persistKey: key)
        }
        let panel = launch()
        XCTAssertFalse(panel.hasSourceChanges)
        panel.setValue("radius", 0.6)
        XCTAssertEqual(panel.sourceEdits().first?.old, .number(0.34))
        panel.markSourceSaved(panel.sourceEdits())
        panel.configure(initial: initial, controls: controls)
        panel.setValue("radius", 0.3)
        XCTAssertEqual(panel.sourceEdits().first?.old, .number(0.6))
        panel.markSourceSaved(panel.sourceEdits())

        let restored = launch()
        restored.setValue("radius", 0.7)
        XCTAssertEqual(restored.sourceEdits().first?.old, .number(0.3))
        restored.configure(initial: Model(radius: 0.32), controls: controls)
        XCTAssertEqual(restored.sourceEdits().first?.old, .number(0.32))
    }

    func testSnapshotCarriesSaveDetails() throws {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        var panel = try XCTUnwrap(DialStore.shared.remoteSnapshot(appName: "Test").panels.first)
        XCTAssertEqual(panel.sourceSite, state.sourceSite)
        XCTAssertEqual(panel.hasSourceChanges, false)
        state.values.radius = 10
        panel = try XCTUnwrap(DialStore.shared.remoteSnapshot(appName: "Test").panels.first)
        XCTAssertEqual(panel.hasSourceChanges, true)
        XCTAssertEqual(DialStore.shared.panels.first?.sourceEdits.map(\.key), ["radius"])
    }

    func testCopyCanBeLimitedToSkippedKeys() {
        let state = DialPanelState(name: "Card", initial: Model(), controls: [])
        state.values.radius = 12
        let text = state.copyInstructionText(keys: ["radius"])
        XCTAssertTrue(text.contains("\"radius\" : 12"), text)
        XCTAssertFalse(text.contains("title"), text)
        XCTAssertTrue(state.copyInstructionText().contains("title"))
    }
}
