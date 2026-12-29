import XCTest
import SwiftUI
import DialkitmacOSCore
import DialkitmacOSProtocol
@testable import DialkitmacOSApp

final class WebInspectorTests: XCTestCase {
    @MainActor
    func testInspectorAndDockHaveSeparatePanels() {
        let motion = DialTimelineState(name: "Motion", clips: [
            "Spin": DialClip(at: 0, duration: 1)
        ], duration: 1, autoplay: false)
        let timeline = motion.panel.panelBox.remoteSnapshot
        func panel(_ name: String) -> DialKitPanelSnapshot {
            .init(id: UUID(), name: name, controls: [], presets: [], activePresetID: nil, nextPresetName: "V2")
        }
        func titles(_ panels: [DialKitPanelSnapshot]) -> [String] {
            DialKitSessionSnapshot(appName: "App", panels: panels).inspectorPanels.map(\.name)
        }
        let demo = panel("Demo")
        XCTAssertEqual(titles([timeline, demo]), ["Demo"])
        XCTAssertEqual(titles([demo, timeline, panel("Card")]), ["Demo", "Card"])
        XCTAssertEqual(titles([timeline]), [])
        XCTAssertTrue(DialKitSessionSnapshot(appName: "App", panels: [demo]).timelinePanels.isEmpty)
        XCTAssertEqual(DialKitSessionSnapshot(appName: "App", panels: [timeline]).timelinePanels, [timeline])
        let mixed = DialKitSessionSnapshot(appName: "App", panels: [demo, timeline, panel("Card")])
        XCTAssertEqual(mixed.timelinePanels, [timeline])
    }

    func testTimelineColorsFollowGroupHeadings() {
        let clip = DialClip(duration: 1)
        let grouped = ["A.enter": clip, "B.enter": clip, "C.exit": clip]
        let groups = TimelineGroup.make(from: grouped)
        XCTAssertEqual(groups.map(\.color), [DialTheme.clip, DialTheme.alternateClip, DialTheme.alternateClip])
        let mixed = TimelineGroup.make(from: grouped.merging(["Pulse": clip, "Spin": clip]) { a, _ in a })
        XCTAssertEqual(mixed.first?.keys, ["Pulse", "Spin"])
        XCTAssertEqual(mixed.map(\.color), [DialTheme.clip, DialTheme.clip, DialTheme.alternateClip, DialTheme.alternateClip])
    }

    func testDockHeightPreservesInspectorSpace() {
        XCTAssertEqual(TimelineDock.clampedHeight(300, available: 680), 300)
        XCTAssertEqual(TimelineDock.clampedHeight(500, available: 360), 228)
        XCTAssertEqual(TimelineDock.clampedHeight(-12, available: 360), 144)
    }

    @MainActor
    func testInspectorAndTimelinesFitMinimumWindowWidths() async throws {
        let service = DialKitInspectorService(port: nil)
        let timeline = DialTimelineState(name: "Poster motion", clips: [
            "Spin": DialClip(at: 0, duration: 2.5),
            "Pulse": DialClip(at: 0.25, steps: [.init(duration: 0.8, to: [:]), .init(duration: 1.2, to: [:])])
        ], duration: 3, autoplay: false)
        let axis = DialAxis(0...100, step: 1)
        var panel = DialKitPanelSnapshot(id: UUID(), name: "Poster", controls: [
            .init(path: "radius", label: "Radius", kind: .slider(value: 8, lowerBound: 0, upperBound: 20, step: 1, unit: "pt")),
            .init(path: "trail", label: "Trail", kind: .path(CGSize(width: 270, height: 134), "")),
            .init(path: "dark", label: "Dark paper", kind: .toggle(value: true)),
            .init(path: "ink", label: "Ink", kind: .color(value: "#C5BDDB")),
            .init(path: "bounds", label: "Bounds", kind: .range(axis, [20, 75])),
            .init(path: "angle", label: "Rotation", kind: .angle(step: 1, value: 40)),
            .init(path: "vector", label: "Scale", kind: .vector([axis, axis, axis], linked: true, values: [50, 25, 75])),
            .init(path: "count", label: "Copies", kind: .integer(axis, seed: false, value: 4)),
            .init(path: "origin", label: "Origin", kind: .anchor("center")),
            .init(path: "offset", label: "Offset", kind: .pad(axis, axis, initial: .zero, value: CGPoint(x: 25, y: 60)))
        ], presets: [], activePresetID: nil, nextPresetName: "V2")
        panel.lockedPaths = []
        // A saved collapsed state must still render the full inspector.
        panel.isOpen = false
        panel.pathCanvases = ["trail": .edit]
        panel.supportsVersionGallery = true
        panel.playbackSpeed = 1
        panel.shortcuts = ["radius": "r", "dark": "d"]
        panel.baseVersionName = "V1"
        let motion = timeline.panel.panelBox.remoteSnapshot
        var collapsed = motion
        collapsed.isOpen = false
        let views: [(String, [DialKitPanelSnapshot], CGFloat, ColorScheme)] = [
            ("panel", [panel], 720, .dark),
            ("panel-light", [panel], 720, .light),
            ("timeline", [panel, motion], 720, .dark),
            ("timeline-light", [panel, motion], 420, .light),
            ("timeline-only", [motion], 420, .dark),
            ("timeline-collapsed", [panel, collapsed], 420, .light)
        ]
        let width: CGFloat = 344
        for (name, panels, height, scheme) in views {
            service.handle(.snapshot(.init(appName: "Demo", panels: panels)))
            let content = InspectorView(appearance: .constant(scheme == .light ? .light : .dark))
            let root = content.environmentObject(service).environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: root)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(host.frame.width, width, name)
            XCTAssertLessThanOrEqual(host.frame.height, height, name)
            XCTAssertGreaterThan(host.frame.height, 0)
            if let folder = ProcessInfo.processInfo.environment["DIAL_RENDERS"] {
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
            }
            withExtendedLifetime(window) {}
        }
    }

    @MainActor
    func testUploadsKeepTheirOwnSelectionsAcrossVersionsAndExpireWithControl() {
        let service = DialKitInspectorService(port: nil)
        let id = UUID()
        let values = ["data:image/png;base64,AAAA", "data:image/png;base64,BBBB"]
        for value in values {
            service.rememberImage(panelID: id, path: "cover",
                                  image: .init(id: DialKitControlSnapshot.uploadID(value), name: "same.png", url: value))
        }
        let images = service.imageOptions(panelID: id, path: "cover")
        XCTAssertEqual(images.count, 2)
        XCTAssertNotEqual(images[0].id, images[1].id)
        let panel = DialKitPanelSnapshot(id: id, name: "Art", controls: [
            .init(path: "cover", label: "Cover", kind: .image([], "data:image/"))
        ], presets: [], activePresetID: UUID(), nextPresetName: "V3")
        service.handle(.snapshot(.init(appName: "App", panels: [panel])))
        XCTAssertEqual(service.imageOptions(panelID: id, path: "cover").count, 2)
        service.handle(.snapshot(.init(appName: "App", panels: [])))
        XCTAssertTrue(service.imageOptions(panelID: id, path: "cover").isEmpty)
    }

    func testKeyboardAdjustmentsRespectEdgesAndTheOtherEndpoint() {
        XCTAssertEqual(DialKeyAdjustment.anchor("center", key: .upArrow), "top")
        XCTAssertEqual(DialKeyAdjustment.anchor("right", key: .rightArrow), "right")
        XCTAssertEqual(DialKeyAdjustment.anchor("bottom left", key: .downArrow), "bottom left")
        let axis = DialAxis(0...100, step: 5)
        XCTAssertEqual(DialKeyAdjustment.endpoint([10, 25], index: 0, axis: axis, proposed: 80), [25, 25])
        XCTAssertEqual(DialKeyAdjustment.endpoint([10, 25], index: 1, axis: axis, proposed: 0), [10, 10])
        XCTAssertEqual(DialKeyAdjustment.endpoint([10, 25], index: 1, axis: axis, proposed: 38), [10, 40])
    }

    func testTimelineTargetsStepByDurationAndUsesPhysicsSettlingTime() {
        var clip = DialClip(steps: [.init(duration: 0.8, to: [:]), .init(duration: 1.2, to: [:])])
        let layout = TimelineStepLayout(clip: clip)
        XCTAssertEqual(layout.index(at: 0.39), 0)
        XCTAssertEqual(layout.index(at: 0.4), 1)
        XCTAssertEqual(layout.index(at: 1), 1)
        XCTAssertNil(TimelineStepLayout(clip: DialClip()).index(at: 0))
        clip.steps[0].transition = .spring(.physics(stiffness: 90, damping: 8, mass: 1))
        let boundary = clip.steps[0].length(inheriting: clip.transition) / clip.length
        XCTAssertEqual(TimelineStepLayout(clip: clip).segments[0].upperBound, boundary)
    }

    func testZoomPreservesAnchorAndClampsPanning() {
        var viewport = TimelineViewport()
        viewport.zoom(to: 4, around: 0.25)
        XCTAssertEqual((viewport.offset + 0.25) / viewport.scale, 0.25)
        viewport.pan(by: -99)
        XCTAssertEqual(viewport.offset, 0)
        viewport.reveal(0.8)
        XCTAssertEqual(viewport.offset, 2.2, accuracy: 0.0001)
        viewport.pan(by: 99)
        XCTAssertEqual(viewport.offset, 3)
        viewport.zoom(to: 0.5, around: 1)
        XCTAssertEqual(viewport, TimelineViewport())
    }

    func testShortcutModifiersModesAndDeclarationOrder() {
        func slider(_ path: String) -> DialKitControlSnapshot {
            .init(path: path, label: path, kind: .slider(value: 1, lowerBound: 0, upperBound: 50, step: 0.1, unit: nil))
        }
        var panel = DialKitPanelSnapshot(id: UUID(), name: "Panel", controls: [
            .init(path: "group", label: "Group", kind: .group(collapsed: false, controls: [slider("group.a")])),
            slider("b"), slider("c")
        ], presets: [], activePresetID: nil, nextPresetName: "V2")
        panel.shortcuts = ["b": "a"]
        panel.shortcutOptions = ["group.a": .init("A", interaction: .drag, mode: .coarse),
                                 "c": .init(modifier: .option, interaction: .scrollOnly, mode: .fine)]
        XCTAssertEqual(panel.shortcutTarget(key: "a", flags: [])?.path, "group.a")
        XCTAssertNil(panel.shortcutTarget(key: "a", flags: .shift))
        XCTAssertNil(panel.shortcutTarget(key: "a", flags: .control))
        XCTAssertEqual(panel.shortcutTarget(key: nil, flags: .option)?.path, "c")
        XCTAssertNil(panel.shortcutTarget(key: nil, flags: [.option, .shift]))
        XCTAssertEqual(panel.shortcut(for: "c")?.increment(span: 50, step: 0.1), 0.5)
        XCTAssertEqual(panel.shortcut(for: "group.a")?.increment(span: 50, step: 0.1), 5)
        XCTAssertEqual(panel.shortcut(for: "b")?.increment(span: 50, step: 0.1), 0.1)
    }
}
