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
