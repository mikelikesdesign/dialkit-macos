import XCTest
import DialkitmacOSProtocol
import DialkitmacOSSourceSave
@testable import DialkitmacOSCore
@testable import DialkitmacOSAgent
@testable import DialkitmacOSApp

#if DEBUG
@MainActor
final class AuthorizedSaveTests: XCTestCase {
    struct Config: Codable, Equatable { var radius = 1 }

    func testSourceSavePreservesExactIntegersAcrossEditsAndReset() throws {
        struct Settings: Codable, Equatable {
            var seed = 9_007_199_254_740_993
            var count = Int.max
            var identifier = UInt64.max
            var title = "Card"
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("View.swift")
        let source = #"let p = DialPanelState(name: "Card", initial: Settings(seed: 0x20_0000_0000_0001, count: 9223372036854775807, identifier: 18446744073709551615, title: "Card"), controls: [])"#
        try source.write(to: file, atomically: true, encoding: .utf8)
        let panel = DialPanelState(name: "Card", initial: Settings(), controls: [
            .seed("seed", keyPath: \.seed, range: Int.min...Int.max),
            .stepper("count", keyPath: \.count, range: Int.min...Int.max),
            .text("title", keyPath: \.title)
        ])
        func save() throws -> [Bool] {
            let data = try JSONEncoder().encode(panel.sourceEdits().map(\.withoutImageData))
            let edits = try JSONDecoder().decode([DialKitSourceEdit].self, from: data)
            let outcome = SourceSaver(root: folder).apply(.init(file: file.path, line: 1, type: "Settings", edits: edits))
            panel.markSourceSaved(outcome.savedEdits(from: edits))
            return outcome.results.map(\.saved)
        }
        panel.setValue("title", "New")
        XCTAssertEqual(try save(), [true])
        panel.resetValues()
        XCTAssertEqual(panel.values, Settings(title: "New"))
        XCTAssertFalse(panel.hasSourceChanges)

        panel.setValue("seed", 9_007_199_254_740_992)
        panel.setValue("count", Int.min)
        XCTAssertEqual(try save(), [true, true])
        XCTAssertFalse(panel.hasSourceChanges)
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains("seed: 9007199254740992, count: -9223372036854775808"))

        // The adjacent number on disk rounds to the same Double as the baseline.
        let manual = saved.replacingOccurrences(of: "9007199254740992", with: "9007199254740993")
        try manual.write(to: file, atomically: true, encoding: .utf8)
        panel.setValue("seed", -9_007_199_254_740_993)
        XCTAssertEqual(try save(), [false])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), manual)
        try saved.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try save(), [true])
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("seed: -9007199254740993"))
        XCTAssertFalse(panel.hasSourceChanges)

        panel.setValue("count", Int.max)
        panel.values.identifier = UInt64.max - 1
        XCTAssertEqual(try save(), [true, true])
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("count: 9223372036854775807, identifier: 18446744073709551614"))
        XCTAssertFalse(panel.hasSourceChanges)
    }

    func testNestedVectorGuardsUntouchedCoordinatesAndMergesOnlySavedValues() throws {
        struct Style: Codable, Equatable { var scale = [0.34, 0.86, 0.42] }
        struct Card: Codable, Equatable { var style = Style() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Card.swift")
        let source = #"let p = DialPanelState(name: "Card", initial: Card(style: Style(scale: [0.34, 0.86, 0.42])), controls: [])"#
        let panel = DialPanelState(name: "Card", initial: Card(), controls: [
            .vector("scale", keyPath: \.style.scale, range: 0...1, step: 0.1)
        ])
        panel.setValue("scale", [0.5, 0.9, 0.4])
        let edits = panel.sourceEdits()
        func save() -> SourceSaver.Outcome {
            SourceSaver(root: folder).apply(.init(file: file.path, line: 1, type: "Card", edits: edits))
        }
        let manual = source.replacingOccurrences(of: "0.86", with: "0.88")
        try manual.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(save().results.map(\.saved), [false])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), manual)
        try source.write(to: file, atomically: true, encoding: .utf8)
        let outcome = save()
        XCTAssertEqual(outcome.results.map(\.saved), [true])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), source.replacingOccurrences(of: "0.34", with: "0.5"))
        panel.setValue("scale", [0.5, 0.7, 0.4])
        panel.markSourceSaved(outcome.savedEdits(from: edits))
        XCTAssertTrue(panel.hasSourceChanges)
        XCTAssertEqual(panel.sourceEdits().first?.old, .object(["scale": .array([.number(0.5), .number(0.86), .number(0.42)])]))
        panel.resetValues()
        XCTAssertEqual(panel.values.style.scale, [0.5, 0.9, 0.4])
        XCTAssertFalse(panel.hasSourceChanges)
    }

    func testReversedRangeKeepsSourceOrderAcrossSavesAndRebuild() throws {
        struct Style: Codable, Equatable { var limits = [0.86, 0.24] }
        struct Card: Codable, Equatable { var style = Style(); var vector = [0.86, 0.24] }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("View.swift")
        let source = #"let p = DialPanelState(name: "Card", initial: Card(style: Style(limits: [0.86, 0.24]), vector: [0.86, 0.24]), controls: [])"#
        try source.write(to: file, atomically: true, encoding: .utf8)
        let controls: [DialControl<Card>] = [
            .range("band", keyPath: \.style.limits, range: 0...1, step: 0.1),
            .vector("pair", keyPath: \.vector, range: 0...1, step: 0.1)
        ]
        let panel = DialPanelState(name: "Card", initial: Card(), controls: controls)
        func save() throws -> String {
            let edits = panel.sourceEdits()
            let outcome = SourceSaver(root: folder).apply(.init(file: file.path, line: 1, type: "Card", edits: edits))
            XCTAssertTrue(outcome.results.allSatisfy(\.saved))
            panel.markSourceSaved(outcome.savedEdits(from: edits))
            XCTAssertFalse(panel.hasSourceChanges)
            return try String(contentsOf: file, encoding: .utf8)
        }
        panel.setValue("band", [0.4, 0.9])
        panel.setValue("pair", [0.4, 0.2])
        XCTAssertTrue(try save().contains("limits: [0.86, 0.4]), vector: [0.4, 0.24]"))
        panel.setValue("band", [0.4, 0.7])
        XCTAssertTrue(try save().contains("limits: [0.7, 0.4]"))
        panel.resetValues()
        let rebuilt = DialPanelState(name: "Card", initial: Card(style: Style(limits: [0.7, 0.4]), vector: [0.4, 0.24]), controls: controls)
        XCTAssertEqual(panel.values, rebuilt.values)
    }

    func testRoundedCoordinatesAndEmptyPathSaveThenSurviveRelaunch() throws {
        struct Drawing: Codable, Equatable {
            var band = [0.34, 0.86]
            var scale = [0.34, 0.86]
            var pad = CGPoint(x: 0.34, y: 0.86)
            var path = ""
        }
        let key = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let storage = try XCTUnwrap(UserDefaults(suiteName: key))
        defer {
            storage.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("View.swift")
        let source = #"let p = DialPanelState(name: "Sketch", initial: Drawing(band: [0.34, 0.86], scale: [0.34, 0.86], pad: CGPoint(x: 0.34, y: 0.86), path: ""), controls: [])"#
        try source.write(to: file, atomically: true, encoding: .utf8)
        func launch() -> DialPanelState<Drawing> {
            let axis = DialAxis(0...1, step: 0.1)
            return DialPanelState(name: "Sketch", initial: Drawing(), controls: [
                .range("band", keyPath: \.band, range: 0...1, step: 0.1),
                .vector("scale", keyPath: \.scale, range: 0...1, step: 0.1),
                .pad("pad", keyPath: \.pad, x: axis, y: axis),
                .path("path", keyPath: \.path)
            ], persistKey: key, storage: storage)
        }
        func save(_ panel: DialPanelState<Drawing>) throws -> SourceSaver.Outcome {
            let data = try JSONEncoder().encode(panel.sourceEdits().map(\.withoutImageData))
            let edits = try JSONDecoder().decode([DialKitSourceEdit].self, from: data)
            let result = SourceSaver(root: folder).apply(.init(file: file.path, line: 1, type: "Drawing", edits: edits))
            panel.markSourceSaved(result.savedEdits(from: edits))
            return result
        }
        let panel = launch()
        XCTAssertFalse(panel.hasSourceChanges)
        XCTAssertEqual(panel.values.band, [0.3, 0.9])
        XCTAssertFalse(panel.values.path.isEmpty)
        let stroke = "M 0 0 C 10 10 20 20 30 30"
        panel.setValue("band", [0.5, 0.9])
        panel.setValue("scale", [0.5, 0.9])
        panel.setValue("pad", CGPoint(x: 0.5, y: 0.9))
        panel.setValue("path", stroke)
        // Manual edits, even ones that round to the same coordinates, still win.
        let manual = source.replacingOccurrences(of: "0.34", with: "0.32")
            .replacingOccurrences(of: "path: \"\"", with: "path: \"M 0 0 C 3 4 5 6 7 8\"")
        try manual.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try save(panel).results.map(\.saved), [false, false, false, false])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), manual)
        try source.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try save(panel).results.filter(\.saved).map(\.key), ["band", "pad", "path", "scale"])
        XCTAssertFalse(panel.hasSourceChanges)
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains("band: [0.5, 0.86], scale: [0.5, 0.86], pad: CGPoint(x: 0.5, y: 0.86), path: \"\(stroke)\""))

        let restored = launch()
        XCTAssertFalse(restored.hasSourceChanges)
        restored.setValue("band", [0.5, 0.8])
        restored.setValue("scale", [0.5, 0.8])
        restored.setValue("pad", CGPoint(x: 0.5, y: 0.8))
        XCTAssertEqual(try save(restored).results.filter(\.saved).map(\.key), ["band", "pad", "scale"])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), saved.replacingOccurrences(of: "0.86", with: "0.8"))
        XCTAssertFalse(restored.hasSourceChanges)
        restored.setValue("scale", [0.2, 0.7])
        restored.setValue("path", "M 0 0 C 1 2 3 4 5 6")
        XCTAssertEqual(try save(restored).results.filter(\.saved).map(\.key), ["path", "scale"])
        XCTAssertFalse(restored.hasSourceChanges)
    }

    func testRoundedSliderChecksTheOriginalLiteralAndPreservesManualEdits() throws {
        struct Style: Codable, Equatable { var width = 0.34; var height = 0.26 }
        struct Card: Codable, Equatable { var style = Style() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Card.swift")
        let source = #"let p = DialPanelState(name: "Card", initial: Card(style: Style(width: 0.34, height: 0.26)), controls: [])"#
        try source.write(to: file, atomically: true, encoding: .utf8)
        let panel = DialPanelState(name: "Card", initial: Card(), controls: [
            .slider("width", keyPath: \.style.width, range: 0...1, step: 0.1),
            .slider("height", keyPath: \.style.height, range: 0...1, step: 0.1)
        ])
        func save() -> SourceSaver.Outcome {
            let edits = panel.sourceEdits()
            let result = SourceSaver(root: folder).apply(.init(file: file.path, line: 1, type: "Card", edits: edits))
            panel.markSourceSaved(result.savedEdits(from: edits))
            return result
        }
        XCTAssertEqual(panel.values.style.width, 0.3)
        XCTAssertFalse(panel.hasSourceChanges)
        panel.setValue("width", 0.6)
        XCTAssertEqual(save().results.filter(\.saved).map(\.path), ["style.width"])
        XCTAssertFalse(panel.hasSourceChanges)
        let saved = source.replacingOccurrences(of: "0.34", with: "0.6")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), saved)

        // Both numbers round to 0.3. The second one was typed in Xcode.
        let manual = saved.replacingOccurrences(of: "0.26", with: "0.28")
        try manual.write(to: file, atomically: true, encoding: .utf8)
        panel.setValue("height", 0.8)
        XCTAssertEqual(save().results.map(\.saved), [false])
        XCTAssertTrue(panel.hasSourceChanges)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), manual)
    }

    func testPartialNestedSaveKeepsResetAndDraftInSync() throws {
        struct Style: Codable, Equatable { var width = 10; var height = 20 }
        struct Card: Codable, Equatable { var style = Style() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("View.swift")
        let source = #"let p = DialPanelState(name: "Card", initial: Card(style: Style(width: 10, height: defaultHeight())), controls: [])"#
        try source.write(to: file, atomically: true, encoding: .utf8)
        let panel = DialPanelState(name: "Card", initial: Card(), controls: [
            .slider("width", keyPath: \.style.width), .slider("height", keyPath: \.style.height)
        ])
        panel.values.style.height = 25
        panel.newVersion()
        panel.values.style = Style(width: 15, height: 30)
        let edits = panel.sourceEdits()
        let outcome = SourceSaver(root: folder).apply(.init(file: file.path, line: 1, type: "Card", edits: edits))
        XCTAssertEqual(outcome.results.filter(\.saved).map(\.path), ["style.width"])
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("width: 15, height: defaultHeight()"))
        panel.values.style.width = 17
        let reply = try JSONEncoder().encode(outcome.savedEdits(from: edits))
        panel.markSourceSaved(try JSONDecoder().decode([DialKitSourceEdit].self, from: reply))
        XCTAssertEqual(panel.values.style, Style(width: 17, height: 30))
        XCTAssertEqual(panel.sourceEdits().first?.old, .object(["width": .number(15), "height": .number(20)]))
        panel.newVersion()
        XCTAssertEqual(panel.presets.first?.values.style, Style(width: 15, height: 25))
        panel.reset()
        XCTAssertEqual(panel.values.style, Style(width: 15, height: 20))
        XCTAssertFalse(panel.hasSourceChanges)
    }

    func testOnlyCurrentAuthorizedPreviewCanCommitAndAcknowledge() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = folder.appendingPathComponent("App.xcodeproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let registry = DialKitSaveRegistry(directory: folder.appendingPathComponent("grants"))
        let grant = try DialKitSaveGrant(project: project, target: "App", additionalRoots: [])
        try registry.register(grant)
        let file = folder.appendingPathComponent("View.swift")
        let original = "let panel = DialPanelState(name: \"Card\", initial: Config(radius: 1), controls: [])"
        try original.write(to: file, atomically: true, encoding: .utf8)
        let panel = DialPanelState(name: "Card", initial: Config(), controls: [],
                                   sourceFile: file.path, sourceLine: 1)
        panel.values.radius = 2
        let site = try XCTUnwrap(panel.sourceSite)
        let service = DialKitInspectorService(port: nil, healthCheckInterval: .milliseconds(100), saveRegistry: registry)
        try await wait { service.listeningPort != nil }
        let port = try XCTUnwrap(service.listeningPort)
        let first = DialKitAgent(previewAppID: "app", saveCredential: grant.credential)
        let next = DialKitAgent(previewAppID: "app", saveCredential: grant.credential)
        defer { first.stop(); next.stop() }
        first.start(appName: "First", port: port)
        try await wait { service.saveSession != nil }
        let retired = try XCTUnwrap(service.saveSession)
        let edits = try await service.requestSourceEdits(panelID: panel.id, site: site, session: retired)
        let request = SourceSaveRequest(file: site.file, line: site.line, type: site.modelType, edits: edits)
        next.start(appName: "Next", port: port)
        try await wait { service.snapshot?.appName == "Next" && service.saveSession != nil }
        XCTAssertFalse(retired.isCurrent)
        XCTAssertTrue(retired.apply(request).files.isEmpty)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), original)
        service.markSourceSaved(panelID: panel.id, edits: edits, session: retired)
        let current = try XCTUnwrap(service.saveSession)
        let verified = try await service.requestSourceEdits(panelID: panel.id, site: site, session: current)
        XCTAssertEqual(verified, edits)
        let outcome = current.apply(.init(file: site.file, line: site.line, type: site.modelType, edits: verified))
        XCTAssertEqual(outcome.files, ["View.swift"], "\(outcome.results)")
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("radius: 2"))
        service.markSourceSaved(panelID: panel.id, edits: verified, session: current)
        try await wait { !panel.hasSourceChanges }
        _ = try registry.revoke(project: grant.project.url)
        try await wait { service.saveSession == nil }
        let remote = try XCTUnwrap(service.snapshot?.panels.first { $0.id == panel.id })
        let copy = try await service.requestCopyInstruction(for: remote)
        XCTAssertTrue(copy.contains("radius"))
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<250 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw DialKitSourceEditsError.timedOut
    }
}
#endif
