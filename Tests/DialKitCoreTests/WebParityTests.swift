import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSCore

@MainActor
final class WebParityTests: XCTestCase {
    struct Values: Codable, Equatable {
        var width = 10.0
        var title = "A"
        var trail = ""
        var curve = DialTransition.easing(duration: 1, bezier: .standard)
    }

    private var controls: [DialControl<Values>] {
        [.slider("width", keyPath: \.width, range: 0...100),
         .text("title", keyPath: \.title),
         .group("layout", children: [.path("trail", keyPath: \.trail)]),
         .transition("curve", keyPath: \.curve)]
    }

    func testResetTimelineRestoresDefaultsInsideCurrentVersion() throws {
        let timeline = DialTimelineState(name: "Motion", clips: ["Spin": DialClip(duration: 1)],
                                         autoplay: false, persistPresets: false)
        timeline.clips["Spin"]?.duration = 2
        timeline.panel.keepEdits()
        timeline.panel.newVersion()
        let version = try XCTUnwrap(timeline.panel.activePresetID)
        timeline.clips["Spin"]?.duration = 3
        timeline.panel.panelBox.perform(.reset(folder: nil))
        XCTAssertEqual(timeline.panel.activePresetID, version)
        XCTAssertEqual(timeline.clips["Spin"]?.duration, 1)
        timeline.panel.clearActivePreset()
        XCTAssertEqual(timeline.clips["Spin"]?.duration, 2)
    }

    func testSourceSavePreservesEarlierVersionsThroughRelaunchAndRebuild() throws {
        let key = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { store.removePersistentDomain(forName: key) }
        func launch(_ defaults: Values) -> DialPanelState<Values> {
            DialPanelState(name: "Test", initial: defaults, controls: controls,
                           persistKey: key, storage: store)
        }
        let panel = launch(Values())
        panel.values.width = 30
        panel.newVersion()
        panel.markSourceSaved(panel.sourceEdits())
        let oldBuild = launch(Values())
        XCTAssertEqual(oldBuild.values.width, 30)
        oldBuild.values.title = "Draft"
        let rebuilt = launch(Values(width: 30, title: "B"))
        XCTAssertEqual(rebuilt.values.width, 30)
        XCTAssertEqual(rebuilt.values.title, "Draft")
        rebuilt.clearActivePreset()
        XCTAssertEqual(rebuilt.values.width, 10)
        XCTAssertEqual(rebuilt.values.title, "B")
        XCTAssertEqual(rebuilt.sourceEdits().map(\.key), ["width"])
    }

    func testReconfiguringInferredSliderPreservesBasePresetAndDraft() throws {
        let key = UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key) }
        let inferred: [DialControl<Values>] = [.slider("width", keyPath: \.width)]
        func launch() -> DialPanelState<Values> {
            DialPanelState(name: "Test", initial: Values(), controls: inferred, persistKey: key)
        }
        let panel = launch()
        panel.setValue("width", 1.0)
        panel.savePreset(named: "Large")
        let id = try XCTUnwrap(panel.activePresetID)
        panel.setValue("width", 25.0)
        panel.keepEdits()
        panel.setValue("width", 27.0)
        panel.configure(controls: inferred)
        XCTAssertEqual(panel.values.width, 27)
        XCTAssertEqual(panel.presets.first?.values.width, 27)
        XCTAssertTrue(panel.hasEdits)

        let restored = launch()
        XCTAssertEqual(restored.values.width, 27)
        restored.newVersion()
        restored.loadPreset(id: id)
        XCTAssertEqual(restored.values.width, 25)
        restored.clearActivePreset()
        XCTAssertEqual(restored.values.width, 1)
    }

    func testReconfiguringInferredSliderUsesSavedBoundsUntilRebuild() {
        let key = UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key) }
        let inferred: [DialControl<Values>] = [.slider("width", keyPath: \.width)]
        let panel = DialPanelState(name: "Test", initial: Values(), controls: inferred, persistKey: key)
        panel.setValue("width", 20.0)
        panel.markSourceSaved(panel.sourceEdits())
        panel.setValue("width", 55.0)
        panel.configure(initial: Values(), controls: inferred)
        XCTAssertEqual(panel.values.width, 55)
        let restored = DialPanelState(name: "Test", initial: Values(), controls: inferred, persistKey: key)
        XCTAssertEqual(restored.values.width, 55)
    }

    func testSavingSmallerDefaultPreservesOtherInferredSliderVersions() throws {
        let key = UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key) }
        let inferred: [DialControl<Values>] = [.slider("width", keyPath: \.width)]
        func launch(_ width: Double) -> DialPanelState<Values> {
            DialPanelState(name: "Test", initial: Values(width: width), controls: inferred, persistKey: key)
        }
        let panel = launch(10)
        panel.savePreset(named: "Large")
        let large = try XCTUnwrap(panel.activePresetID)
        panel.setValue("width", 25.5)
        panel.clearActivePreset()
        panel.setValue("width", 1)
        panel.markSourceSaved(panel.sourceEdits())

        let restored = launch(10)
        XCTAssertEqual(restored.presets.first?.values.width, 25.5)
        restored.configure(controls: inferred)
        XCTAssertEqual(restored.presets.first?.values.width, 25.5)
        let rebuilt = launch(1)
        rebuilt.loadPreset(id: large)
        XCTAssertEqual(rebuilt.values.width, 25.5)
        guard case let .slider(slider) = rebuilt.resolvedControls()[0].kind else { return XCTFail() }
        XCTAssertTrue(slider.range.contains(25.5))
        slider.set(20)
        XCTAssertEqual(rebuilt.values.width, 20)
        rebuilt.setValue("width", 25.5)
        XCTAssertEqual(rebuilt.values.width, 25.5)
        rebuilt.reset()
        XCTAssertEqual(rebuilt.values.width, 1)
    }

    func testResetUsesCurrentLimitsWithoutChangingSourceDefaults() {
        let panel = DialPanelState(name: "Test", initial: Values(width: 80), controls: controls)
        panel.configure(controls: [.slider("width", keyPath: \.width, range: 0...10)])
        XCTAssertEqual(panel.values.width, 10)
        XCTAssertFalse(panel.canReset(in: nil))
        panel.savePreset(named: "Small")
        panel.values.width = 3
        panel.reset(in: "width")
        XCTAssertEqual(panel.values.width, 10)
        XCTAssertNotNil(panel.activePresetID)
        XCTAssertEqual(panel.sourceEdits().first { $0.key == "width" }?.old, .number(80))

        panel.resetValues()
        XCTAssertNil(panel.activePresetID)
        XCTAssertEqual(panel.values.width, 10)
        panel.configure(controls: controls)
        panel.reset()
        XCTAssertEqual(panel.values.width, 80)
    }

    func testPartialSaveThenReconfigureOnlyFollowsManualChanges() {
        let panel = DialPanelState(name: "Test", initial: Values(), controls: controls)
        panel.newVersion()
        panel.values.width = 30
        panel.values.title = "Draft"
        let edits = panel.sourceEdits().filter { $0.key == "width" }
        panel.clearActivePreset()
        panel.markSourceSaved(edits)
        panel.configure(initial: Values(width: 30, title: "B"), controls: controls)
        XCTAssertEqual(panel.values.width, 10)
        XCTAssertEqual(panel.values.title, "B")
        XCTAssertEqual(panel.presets.first?.values.width, 30)
        XCTAssertEqual(panel.presets.first?.values.title, "Draft")
    }

    func testNewDefaultsFollowUntouchedValuesThroughDraftForkAndRelaunch() throws {
        let key = UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: "dialkit.versions." + key) }
        let panel = DialPanelState(name: "Test", initial: Values(), controls: controls, persistKey: key)
        panel.values.width = 30
        panel.newVersion()
        let version = try XCTUnwrap(panel.activePresetID)
        panel.values.title = "Draft"
        panel.configure(initial: Values(width: 15, title: "B"), controls: controls)
        XCTAssertEqual(panel.values.width, 30)
        XCTAssertEqual(panel.values.title, "Draft")
        XCTAssertTrue(panel.hasEdits)
        let restored = DialPanelState(name: "Test", initial: Values(width: 20, title: "C"),
                                      controls: controls, persistKey: key)
        XCTAssertTrue(restored.hasEdits)
        restored.newVersion()
        XCTAssertEqual(restored.values.title, "Draft")
        restored.loadPreset(id: version)
        XCTAssertEqual(restored.values.title, "C")
        XCTAssertEqual(restored.values.width, 30)
        restored.clearActivePreset()
        XCTAssertEqual(restored.values.width, 20)
        XCTAssertEqual(restored.values.title, "C")
        XCTAssertFalse(restored.hasSourceChanges)
    }

    func testValueOnlyPersistenceUsesProvidedStore() throws {
        let key = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { store.removePersistentDomain(forName: key) }
        func make() -> DialPanelState<Values> {
            DialPanelState(name: "Test", initial: Values(), controls: controls,
                           persistKey: key, persistPresets: false, storage: store)
        }
        let panel = make()
        panel.newVersion()
        panel.values.title = "Saved"
        panel.setThumbnail(Data([1]), for: panel.activePresetID)
        let restored = make()
        XCTAssertEqual(restored.values.title, "Saved")
        XCTAssertNil(restored.activePresetID)
        XCTAssertTrue(restored.presets.isEmpty)
        XCTAssertNil(store.object(forKey: "dialkit.versions." + key + ".thumbnails"))
        XCTAssertNil(UserDefaults.standard.object(forKey: "dialkit.versions." + key))
    }

    func testComponentLocksApplyToPastedCurvesGesturesAndReset() throws {
        let panel = DialPanelState(name: "Test", initial: Values(), controls: controls)
        let box = panel.panelBox
        box.perform(.lock(path: "curve.x1", locked: true))
        _ = box.setRemoteMotionComponent(path: "curve", component: .x1(0.97))
        XCTAssertEqual(panel.values.curve, Values().curve)
        let handle = DialKitBezierValue(x1: 0.88, y1: 0.66, x2: 0.8, y2: 0.9)
        _ = box.setRemoteMotionComponent(path: "curve", component: .bezier(handle))
        guard case let .easing(_, bezier) = panel.values.curve else { return XCTFail() }
        XCTAssertEqual(bezier.x1, DialBezier.standard.x1)
        XCTAssertEqual(bezier.y1, 0.66)
        _ = box.setRemoteControlValue(path: "curve", value: .transition(.spring(.time(duration: 0.7, bounce: 0.1))))
        XCTAssertEqual(panel.values.curve, .easing(duration: 1, bezier: bezier))
        panel.reset()
        XCTAssertEqual(panel.values.curve, Values().curve)
        panel.setValue("curve", DialTransition.spring(.default))
        XCTAssertEqual(panel.values.curve, .spring(.default))
    }

    func testPathOverlayAndPanelStateSurviveProtocolRoundTrip() throws {
        let panel = DialPanelState(name: "Test", initial: Values(), controls: controls,
                                   shortcutOptions: ["width": .init("w", modifier: .shift, interaction: .move, mode: .fine)],
                                   defaultCollapsed: true)
        let box = panel.panelBox
        XCTAssertFalse(panel.isOpen)
        box.perform(.setOpen(true))
        XCTAssertTrue(panel.isOpen)
        DialStore.shared.togglePanelOpen(panel.id)
        XCTAssertEqual(DialStore.shared.getPanelOpen(panel.id), false)
        let path = "layout.trail"
        let owners = [UUID(), UUID()]
        owners.forEach { panel.registerCanvas($0, for: path) }
        box.perform(.pathTool(path: path, tool: .draw))
        panel.unregisterCanvas(owners[0], for: path)
        let wire = try JSONEncoder().encode(box.remoteSnapshot)
        let snapshot = try JSONDecoder().decode(DialKitPanelSnapshot.self, from: wire)
        XCTAssertEqual(snapshot.pathCanvases?[path], .draw)
        XCTAssertEqual(snapshot.shortcutOptions, panel.shortcutOptions)
        let (_, binding) = try XCTUnwrap(panel.pathControl(path))
        let stroke = "M 1 2 C 3 4 5 6 7 8"
        binding.set(stroke)
        XCTAssertEqual(panel.values.trail, stroke)
        panel.setLocked(true, for: path)
        XCTAssertEqual(box.remoteSnapshot.pathCanvases?[path], .off)
        binding.set("M 1 2 C 3 4 5 6 9 8")
        XCTAssertEqual(panel.values.trail, stroke)
        panel.unregisterCanvas(owners[1], for: path)
        XCTAssertNil(box.remoteSnapshot.pathCanvases)
    }

    func testLoopRestartsAtDecimalBoundariesWithoutSnappingNearbyFrames() {
        let clip = DialClip(at: 0.4, duration: 0.1, from: ["x": 0], to: ["x": 100], loop: true)
        XCTAssertEqual(clip.sample(at: 0.5).progress, 0)
        XCTAssertEqual(clip.sample(at: 1).progress, 0)
        XCTAssertEqual(clip.sample(at: 0.5, ended: true).progress, 1)
        XCTAssertGreaterThan(clip.sample(at: 0.499999).progress, 0.99)
        XCTAssertGreaterThan(clip.sample(at: 0.500001).progress, 0)
        let tracks = DialClip(at: 0.1, loop: true, props: [
            "x": DialTrack(delay: 0.3, from: 2, to: 10, duration: 0.1)
        ])
        XCTAssertEqual(tracks.sample(at: 0.5).current["x"], 2)
        XCTAssertEqual(tracks.sample(at: 0.2, wrapped: 0.3).current["x"], 2)
    }

    func testInternalSpringBoundariesUseTimelineCoordinates() {
        let spring = DialTransition.spring(.time(duration: 0.2, bounce: 0.4))
        let steps = [DialStep(duration: 0.2, to: ["value": 100]), DialStep(duration: 1, to: ["value": 200])]
        let clip = DialClip(at: 0.8, from: ["value": 0], transition: spring, steps: steps)
        let prior = clip.sample(at: Double(1).nextDown)
        XCTAssertEqual(prior.step, 0)
        XCTAssertNotEqual(prior.current["value"], 100)
        XCTAssertEqual(clip.sample(at: 1).step, 1)
        XCTAssertEqual(clip.sample(at: 1).current["value"], 100)
        XCTAssertEqual(clip.sample(at: 1.01).step, 1)
        let tracks = DialClip(at: 0.4, transition: spring, props: [
            "x": .init(delay: 0.4, from: 0, steps: steps)
        ])
        XCTAssertNotEqual(tracks.sample(at: Double(1).nextDown).current["x"], 100)
        XCTAssertEqual(tracks.sample(at: 1).current["x"], 100)
        var looping = clip
        looping.loop = true
        XCTAssertEqual(looping.sample(at: 1).step, 1)
        XCTAssertEqual(looping.sample(at: 1, wrapped: looping.length).current["value"], 100)
        XCTAssertEqual(looping.sample(at: 1 + looping.length).step, 1)
    }

    func testSpringSequencesLandExactlyOnTargetsAtCompletion() {
        let spring = DialTransition.spring(.time(duration: 0.5, bounce: 0.8))
        let steps = [DialStep(duration: 0.2, to: ["value": 0]), DialStep(duration: 0.5, to: ["value": 100])]
        let sequence = DialClip(from: ["value": -10], transition: spring, steps: steps)
        let delayed = DialClip(at: 1.5, transition: spring, props: [
            "x": DialTrack(delay: 0.3, from: -10, steps: steps)
        ])
        let offset = DialClip(at: 0.4, duration: 0.1, from: ["x": 0], to: ["x": 100], transition: spring)
        for clip in [sequence, delayed, offset] {
            let end = clip.at + clip.length
            XCTAssertFalse(clip.sample(at: end - 0.001).done)
            for time in [end, end + 1] {
                let sample = clip.sample(at: time)
                XCTAssertTrue(sample.done)
                XCTAssertEqual(sample.progress, 1)
                XCTAssertEqual(sample.current, sample.to)
            }
        }
    }

    func testPhysicsControlsLengthAndEffectiveCurveFollowsBar() throws {
        let spring = DialTransition.spring(.physics(stiffness: 100, damping: 10, mass: 1))
        var clip = DialClip(duration: 5, transition: spring)
        XCTAssertEqual(clip.length, spring.timelineDuration)
        clip.resize(to: 10)
        XCTAssertEqual(clip.duration, 5)
        XCTAssertEqual(clip.length, spring.timelineDuration)
        let ease = DialTransition.easing(duration: 0.3, bezier: .standard)
        clip.transition = ease
        XCTAssertEqual(clip.length, 5)
        XCTAssertEqual(clip.sample(at: 1).transition, .easing(duration: 5, bezier: .standard))
        let seq = DialClip(from: ["x": 0], transition: spring, steps: [
            .init(duration: 5, to: ["x": 10]), .init(duration: 1, to: ["x": 20], transition: ease)
        ])
        XCTAssertEqual(seq.length, spring.timelineDuration + 1)
        XCTAssertEqual(seq.sample(at: spring.timelineDuration + 0.1).step, 1)
        let track = DialTrack(delay: 1, from: 0, to: 10, duration: 5)
        let composite = DialClip(transition: spring, props: ["x": track])
        XCTAssertEqual(composite.length, spring.timelineDuration + 1)
        XCTAssertEqual(composite.sample(at: 3).current["x"], 10)
        XCTAssertNil(composite.sample(at: 0).transition)
    }
}
