import Combine
import DialkitmacOSProtocol
import XCTest
@testable import DialkitmacOSCore
@testable import DialkitmacOSAgent
@testable import DialkitmacOSApp

@MainActor
final class DialKitLiveControlsTests: XCTestCase {
    private struct Model: Codable, Equatable {
        var band = [0.0, 100.0]
        var tilt = 10.0
        var center = CGPoint.zero
        var image = ""
        var fill = "#FFF"
        var scale = [1.0, 2.0]
        var seed = 1
        var progress = 0.0
        var count = 4
        var origin = "center"
        var path = ""
    }

    func testInspectorEditsUploadsSamplesLocksAndVersions() async throws {
        var reads = 0
        let panel = DialPanelState(name: "Poster", initial: Model(), controls: [
            .group("layout", children: [
                .range("band", keyPath: \.band),
                .angle("tilt", keyPath: \.tilt),
                .pad("center", keyPath: \.center),
                .vector("scale", keyPath: \.scale, linked: true),
                .anchor("origin", keyPath: \.origin),
            ]),
            .image("image", keyPath: \.image),
            .color("fill", keyPath: \.fill),
            .seed("seed", keyPath: \.seed),
            .progress("progress", keyPath: \.progress),
            .stepper("count", keyPath: \.count),
            .path("path", keyPath: \.path),
            .monitor("clock") { reads += 1; return 42 },
        ])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = folder.appendingPathComponent("Test.xcodeproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let registry = DialKitSaveRegistry(directory: folder.appendingPathComponent("grants"))
        let grant = try DialKitSaveGrant(project: project, target: "Test", additionalRoots: [])
        try registry.register(grant)
        let (service, agent) = try await connect(panel.id, registry: registry, credential: grant.credential)
        try await wait { service.saveSession != nil }
        defer { agent.stop() }
        let id = panel.id
        let owner = UUID()
        panel.registerCanvas(owner, for: "path")
        service.command(.pathTool(path: "path", tool: .edit), panelID: id)
        service.command(.setOpen(false), panelID: id)
        try await wait {
            let remote = service.snapshot?.panels.first { $0.id == id }
            return remote?.isOpen == false && remote?.pathCanvases?["path"] == .edit
        }
        panel.unregisterCanvas(owner, for: "path")
        panel.setOpen(true)
        XCTAssertEqual(reads, 0)
        var sample: Double?
        let subscription = service.samples.sink { sample = $0.2 }
        defer { subscription.cancel() }
        service.sample(panelID: id, path: "clock")
        try await wait { sample == 42 }
        XCTAssertEqual(reads, 1)
        func edit(_ path: String, _ value: DialKitControlValue) {
            service.setControlValue(panelID: id, path: path, value: value)
        }
        edit("layout.band", .numbers([76, -4]))
        edit("layout.tilt", .number(400))
        edit("layout.center", .numbers([-1.5, 0.3]))
        edit("layout.scale", .numbers([2, 4]))
        edit("layout.origin", .string("bottom"))
        edit("seed", .number(99))
        edit("progress", .number(0.52))
        edit("count", .number(6))
        edit("path", .string("M 3 4 C 1 2 4 8 9 2"))
        let gradient = "linear-gradient(120deg, #f00, #00f)"
        edit("fill", .string(gradient))
        try await wait { panel.values.fill == gradient }
        XCTAssertEqual(panel.values.band, [0, 76])
        XCTAssertEqual(panel.values.tilt, 40)
        XCTAssertEqual(panel.values.center, CGPoint(x: -1, y: 0.3))
        XCTAssertEqual(panel.values.scale, [2, 4])
        XCTAssertEqual(panel.values.origin, "bottom")
        XCTAssertEqual(panel.values.seed, 99)
        XCTAssertEqual(panel.values.progress, 0.52)
        XCTAssertEqual(panel.values.count, 6)
        XCTAssertEqual(panel.values.path, "M 3 4 C 1 2 4 8 9 2")
        service.command(.lock(path: "layout.tilt", locked: true), panelID: id)
        edit("layout.tilt", .number(170))
        service.command(.reset(folder: "layout"), panelID: id)
        try await wait { panel.values.center == .zero }
        XCTAssertEqual(panel.values.tilt, 40)
        let image = "data:image/png;base64," + String(repeating: "a", count: 1_200_000)
        service.setImage(panelID: id, path: "image", value: image)
        let imageID = DialKitControlSnapshot.uploadID(image)
        try await wait {
            let remote = service.snapshot?.panels.first { $0.id == id }
            return panel.values.image == image && remote?.controls.first { $0.path == "image" }?.imageID == imageID
        }
        let session = try XCTUnwrap(service.saveSession)
        let site = try XCTUnwrap(service.snapshot?.panels.first { $0.id == id }?.sourceSite)
        let edits = try await service.requestSourceEdits(panelID: id, site: site, session: session)
        _ = try registry.revoke(project: grant.project.url)
        XCTAssertFalse(session.isCurrent)
        XCTAssertEqual(edits.first { $0.key == "image" }?.new, .string("data:image/"))
        XCTAssertTrue(edits.contains { $0.key == "fill" })
        service.savePreset(panelID: id, name: "Variation")
        try await wait { panel.activePresetID != nil }
        service.clearActivePreset(panelID: id)
        try await wait { panel.activePresetID == nil }
        XCTAssertEqual(panel.values.tilt, 10)
        XCTAssertEqual(panel.presets.first?.values.tilt, 40)
        XCTAssertEqual(service.thumbnail(panelID: id, presetID: nil), Data([1]))
    }

    func testTimelineTransportAndClipEditing() async throws {
        let clip = DialClip(at: 0, duration: 2, from: ["x": 0], to: ["x": 50])
        let motion = DialTimelineState(name: "Motion", clips: ["spin": clip], autoplay: false)
        let id = motion.panel.id
        let (service, agent) = try await connect(id)
        defer { agent.stop(); motion.pause() }
        XCTAssertNil(service.saveSession)
        let timeline = try XCTUnwrap(service.snapshot?.panels.first { $0.id == id }?.timeline)
        XCTAssertEqual(timeline.clips.decode(as: [String: DialClip].self)?["spin"], clip)
        var updated = clip
        updated.at = 0.4
        updated.resize(to: 1.2)
        service.command(.editClip(name: "spin", clip: try XCTUnwrap(DialKitJSONValue(encoding: updated))), panelID: id)
        service.command(.seek(0.8), panelID: id)
        try await wait { motion.time == 0.8 }
        XCTAssertEqual(motion.clips["spin"], updated)
        XCTAssertEqual(motion.duration, 1.6, accuracy: 0.001)
        service.command(.play, panelID: id)
        try await wait { motion.time > 0.8 }
        service.command(.pause, panelID: id)
        try await wait { !motion.isPlaying }
        XCTAssertTrue(motion.panel.hasEdits)
        XCTAssertTrue(motion.panel.copyInstructionText().contains("clips passed to DialTimelineState"))
    }

    private func connect(_ id: UUID, registry: DialKitSaveRegistry = .init(),
                         credential: DialKitSaveCredential? = nil) async throws -> (DialKitInspectorService, DialKitAgent) {
        let service = DialKitInspectorService(port: nil, saveRegistry: registry)
        try await wait { service.listeningPort != nil }
        let agent = DialKitAgent(previewAppID: nil, saveCredential: credential)
        agent.versionThumbnailProvider = { Data([1]) }
        agent.start(appName: "Live test", port: try XCTUnwrap(service.listeningPort))
        try await wait { service.thumbnail(panelID: id, presetID: nil) != nil }
        return (service, agent)
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<250 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw DialKitCopyTransferError.timedOut
    }
}
