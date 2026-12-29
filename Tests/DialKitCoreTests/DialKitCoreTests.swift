import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSCore

@MainActor
final class DialKitCoreTests: XCTestCase {
    struct DemoModel: Codable, Equatable {
        var opacity: Double = 0.5
        var enabled = true
        var title = "Hello"
        var accent = "#FF0000"
        var variant = "primary"
        var spring: DialSpring = .default
        var transition: DialTransition = .default
    }

    override func setUp() {
        super.setUp()
        DialStore.shared.resetForTesting()
    }

    func testRecreatedPanelTargetsVisibleInstanceAndOldCleanupCannotRemoveIt() {
        let id = UUID()
        var old: DialPanelState<DemoModel>? = DialPanelState(id: id, name: "Preview", initial: DemoModel(), controls: [
            .toggle("enabled", keyPath: \.enabled)
        ])
        let current = DialPanelState(id: id, name: "Preview", initial: DemoModel(), controls: [
            .toggle("enabled", keyPath: \.enabled)
        ])
        old?.activate()
        current.activate()
        old?.deactivate()
        XCTAssertEqual(DialStore.shared.remoteSnapshot(appName: "Preview").panels.map(\.id), [id])
        XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: id, path: "enabled", value: .bool(false)))
        XCTAssertFalse(current.values.enabled)
        XCTAssertTrue(old?.values.enabled == true)
        old = nil
        XCTAssertEqual(DialStore.shared.remoteSnapshot(appName: "Preview").panels.count, 1)
        current.deactivate()
        XCTAssertTrue(DialStore.shared.remoteSnapshot(appName: "Preview").panels.isEmpty)
        current.activate()
        XCTAssertEqual(DialStore.shared.remoteSnapshot(appName: "Preview").panels.count, 1)
    }

    func testIntegerConversionSaturatesAtRepresentableEndpoints() {
        XCTAssertEqual(Int(dialDoubleValue: Double(Int.max)), Int.max)
        XCTAssertEqual(Int(dialDoubleValue: Double(Int.min)), Int.min)
        XCTAssertEqual(Int(dialDoubleValue: .greatestFiniteMagnitude), Int.max)
        XCTAssertEqual(Int(dialDoubleValue: -.greatestFiniteMagnitude), Int.min)
        XCTAssertEqual(Int(dialDoubleValue: .infinity), Int.max)
        XCTAssertEqual(Int(dialDoubleValue: -.infinity), Int.min)
        XCTAssertEqual(Int(dialDoubleValue: .nan), 0)
        XCTAssertEqual(Int(dialDoubleValue: 4.6), 5)
        XCTAssertEqual(Int(dialDoubleValue: -4.6), -5)
    }

    func testInspectorRoundTripsExactIntegerStepsAndSeedBounds() throws {
        struct Model: Codable, Equatable { var value = 9_007_199_254_740_992; var seed = Int.max }
        let panel = DialPanelState(name: "Integers", initial: Model(), controls: [
            .stepper("value", keyPath: \.value, range: Int.min...Int.max),
            .seed("seed", keyPath: \.seed, range: (Int.max - 1)...Int.max)
        ])
        let snapshot = DialStore.shared.remoteSnapshot(appName: "App")
        let data = try JSONEncoder().encode(snapshot)
        let controls = try JSONDecoder().decode(DialKitSessionSnapshot.self, from: data).panels[0].controls
        guard case let .integer(axis, _, current) = controls[0].kind,
              case let .integer(seedAxis, _, seed) = controls[1].kind else { return XCTFail("Missing integers") }
        func send(_ path: String, _ value: Int) throws {
            let bytes = try JSONEncoder().encode(DialKitControlValue.integerEdit(value))
            let update = try JSONDecoder().decode(DialKitControlValue.self, from: bytes)
            XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: panel.id, path: path, value: update))
        }
        XCTAssertEqual(axis.integers.range, Int.min...Int.max)
        try send("value", axis.integers.adjusted(current, steps: 1))
        XCTAssertEqual(panel.values.value, 9_007_199_254_740_993)
        try send("value", axis.integers.adjusted(panel.values.value, steps: -1))
        XCTAssertEqual(panel.values.value, current)
        XCTAssertEqual(axis.integers.adjusted(Int.max - 1, steps: 10), Int.max)
        XCTAssertEqual(axis.integers.adjusted(Int.min + 1, steps: -10), Int.min)
        XCTAssertEqual(seedAxis.integers.range, (Int.max - 1)...Int.max)
        try send("seed", seedAxis.integers.roll(excluding: seed))
        XCTAssertEqual(panel.values.seed, Int.max - 1)
        try send("seed", seedAxis.integers.roll(excluding: panel.values.seed))
        XCTAssertEqual(panel.values.seed, Int.max)
        XCTAssertEqual(DialKitControlValue.integerEdit(42), .number(42))
    }

    func testIntegerAxisSupportsOlderSnapshotsAndHugeSteps() throws {
        let legacy = DialAxis(Double(Int.min)...Double(Int.max), step: 1)
        let decoded = try JSONDecoder().decode(DialAxis.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(decoded.integers.range, Int.min...Int.max)
        XCTAssertNotEqual(decoded.integers.roll(excluding: Int.max), Int.max)
        let axis = DialIntegerAxis(range: Int.min...Int.max, step: Int.max)
        XCTAssertEqual(axis.adjusted(Int.min, steps: 2), Int.max - 1)
        XCTAssertEqual(axis.adjusted(Int.min, steps: 10), Int.max - 1)
        XCTAssertEqual(axis.adjusted(Int.max - 1, steps: -10), Int.min)
        XCTAssertEqual(DialIntegerAxis(range: 4...4, step: 1).roll(excluding: 4), 4)
    }

    func testStepperSnapsExactlyAcrossFullIntegerRange() {
        struct Model: Codable, Equatable { var value = Int.min + 1 }
        let panel = DialPanelState(name: "Stepper", initial: Model(), controls: [
            .stepper("value", keyPath: \.value, range: Int.min...Int.max, step: 4)
        ])
        XCTAssertEqual(panel.values.value, Int.min)
        panel.setValue("value", Int.min + 2)
        XCTAssertEqual(panel.values.value, Int.min + 4)
        panel.setValue("value", Int.max - 2)
        XCTAssertEqual(panel.values.value, Int.max - 3)
        panel.setValue("value", Int.max)
        XCTAssertEqual(panel.values.value, Int.max)
    }

    func testLargeIntegerSliderInitializationAndEditsKeepTypedBounds() {
        struct Model: Codable, Equatable { var value: Int }
        for range in [0...Int.max, Int.min...0, (Int.max - 1)...(Int.max - 1),
                      Int.min...(Int.min + 1)] {
            let panel = DialPanelState(name: "Large integer", initial: Model(value: range.upperBound), controls: [
                .slider("value", keyPath: \.value, range: range, step: 1)
            ])
            XCTAssertEqual(panel.values.value, range.upperBound)
            for endpoint in [range.lowerBound, range.upperBound] {
                XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: panel.id, path: "value", value: .number(Double(endpoint))))
                XCTAssertTrue(range.contains(panel.values.value))
            }
        }
    }

    func testZeroDurationModelModeSwitchProducesValidSpring() {
        for duration in [0.0, 0.05, 0.7] {
            let next = DialTransition.easing(duration: duration, bezier: .standard).switching(to: .simple)
            XCTAssertEqual(next, .spring(.time(duration: duration == 0 ? 0.1 : duration, bounce: 0.2)))
        }
    }

    func testPhysicsResolutionPreservesValuesBelowEditorBounds() {
        let physics = DialSpring.physics(stiffness: 0.5, damping: 0, mass: 0.05).resolvedPhysics
        XCTAssertEqual(physics, ResolvedSpringPhysics(stiffness: 0.5, damping: 0, mass: 0.05))
        let invalid = DialSpring.physics(stiffness: .nan, damping: -.infinity, mass: 0).resolvedPhysics
        XCTAssertEqual(invalid, ResolvedSpringPhysics(stiffness: 1, damping: 1, mass: 0.1))
    }

    func testSliderNormalizationAndRemoteEditsPreserveOffsetRange() {
        struct OffsetModel: Codable, Equatable { var value = 0.05 }
        let state = DialPanelState(name: "Offset", initial: OffsetModel(), controls: [
            .slider("value", keyPath: \.value, range: 0.05...0.25, step: 0.1)
        ])
        XCTAssertEqual(state.values.value, 0.05)
        for value in [0.05, 0.15, 0.25] {
            XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "value", value: .number(value)))
            XCTAssertEqual(state.values.value, value)
        }
    }

    func testIntegerStepInferenceAndExplicitSteps() {
        struct Model: Codable, Equatable { var count = 0 }
        for (range, step, expected) in [
            (0...1, nil, 1.0), (-5...5, nil, 1.0), (0...1000, nil, 10.0),
            (0...10, 2, 2.0), (0...10, 0, 1.0)
        ] as [(ClosedRange<Int>, Int?, Double)] {
            let panel = DialPanelState(name: "Integer", initial: Model(), controls: [
                .slider("count", keyPath: \.count, range: range, step: step)
            ])
            guard case let .slider(slider) = panel.resolvedControls().first?.kind else {
                return XCTFail("Missing slider")
            }
            XCTAssertEqual(slider.step, expected)
        }
    }

    func testAutomaticPresetNamesStayUniqueAfterDeletionAndCustomNames() throws {
        let panel = makeState()
        panel.savePreset(named: "")
        panel.savePreset(named: "")
        XCTAssertEqual(panel.presets.map(\.name), ["V2", "V3"])
        panel.deletePreset(id: try XCTUnwrap(panel.presets.first?.id))
        XCTAssertEqual(panel.nextPresetName, "V4")
        panel.savePreset(named: "Version 4")
        XCTAssertEqual(panel.nextPresetName, "V5")
        panel.savePreset(named: "")
        XCTAssertEqual(panel.presets.map(\.name), ["V3", "Version 4", "V5"])
    }

    func testConsecutiveRemoteAutomaticSavesResolveFreshNames() {
        let panel = makeState()
        XCTAssertTrue(DialStore.shared.saveRemotePreset(panelID: panel.id, name: ""))
        XCTAssertTrue(DialStore.shared.saveRemotePreset(panelID: panel.id, name: ""))
        XCTAssertEqual(panel.presets.map(\.name), ["V2", "V3"])
    }

    func testRoundingClampsAfterSnappingAndPreservesFractionalBounds() {
        XCTAssertEqual(dialRound(0.26, step: 0.1, within: 0.05...0.26), 0.25)
        XCTAssertEqual(dialRound(0.32, step: 0.1, within: 0.05...0.32), 0.32)
        XCTAssertEqual(dialRound(-0.15, step: 0.1, within: -0.25...0.25), -0.15)
        XCTAssertEqual(dialRound(0.3, step: 0.1, within: 0...1), 0.3)
        XCTAssertEqual(dialRound(0.125, step: 0.001, within: 0...1), 0.125)
        XCTAssertEqual(dialRound(0.00000003, step: 0.00000001, within: 0...1), 0.00000003)
    }

    func testPanelRegisterAndUnregisterTracksStore() {
        weak var weakState: DialPanelState<DemoModel>?

        do {
            var state: DialPanelState<DemoModel>? = makeState()
            weakState = state

            XCTAssertEqual(DialStore.shared.panels.map(\.id), [state?.id].compactMap { $0 })

            state = nil
        }

        XCTAssertNil(weakState)
        XCTAssertTrue(DialStore.shared.panels.isEmpty)
    }

    func testReplacedPanelSurvivesPreviousInstanceDeinitialization() {
        let id = UUID()
        var previous: DialPanelState<DemoModel>? = DialPanelState(
            id: id, name: "Old", initial: DemoModel(), controls: []
        )
        var replacement: DialPanelState<DemoModel>? = DialPanelState(
            id: id, name: "New", initial: DemoModel(), controls: [
                .slider("opacity", keyPath: \.opacity, range: 0...1, step: 0.1)
            ]
        )
        weak var weakPrevious = previous
        previous = nil
        XCTAssertNil(weakPrevious)
        XCTAssertEqual(DialStore.shared.remoteSnapshot(appName: "Test").panels.map(\.name), ["New"])
        XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: id, path: "opacity", value: .number(0.8)))
        XCTAssertEqual(replacement?.values.opacity, 0.8)
        replacement = nil
        XCTAssertTrue(DialStore.shared.panels.isEmpty)
    }

    func testResolvedControlMetadataIncludesNestedChildren() {
        let state = makeState()
        let resolved = state.resolvedControls()

        XCTAssertEqual(resolved.map(\.path), ["opacity", "enabled", "title", "accent", "variant", "motion"])

        guard case let .group(group) = resolved.last?.kind else {
            XCTFail("Expected motion group")
            return
        }

        XCTAssertEqual(group.children.map(\.path), ["motion.spring", "motion.transition", "motion.reset"])
    }

    func testConfigurePreservesCompatibleValuesAndClampsInvalidOnes() {
        let state = makeState()
        state.values.opacity = 0.86
        state.values.enabled = false
        state.values.title = "Updated"
        state.values.accent = "oops"
        state.values.variant = "secondary"

        state.configure(
            initial: DemoModel(opacity: 0.2, enabled: true, title: "Base", accent: "#00FF00", variant: "primary"),
            controls: [
                .slider("opacity", keyPath: \.opacity, range: 0.0...0.5, step: 0.1),
                .toggle("enabled", keyPath: \.enabled),
                .text("title", keyPath: \.title),
                .color("accent", keyPath: \.accent),
                .select("variant", keyPath: \.variant, options: ["primary"]),
                .group(
                    "motion",
                    children: [
                        .spring("spring", keyPath: \.spring),
                        .transition("transition", keyPath: \.transition),
                        .action("reset")
                    ]
                )
            ]
        )

        XCTAssertEqual(state.values.opacity, 0.5, accuracy: 0.0001)
        XCTAssertEqual(state.values.enabled, false)
        XCTAssertEqual(state.values.title, "Updated")
        XCTAssertEqual(state.values.accent, "#00FF00")
        XCTAssertEqual(state.values.variant, "primary")
    }

    func testPresetLifecycleAndBaseRestore() throws {
        let state = makeState()
        state.values.opacity = 0.8

        state.savePreset(named: "Hero")
        let firstPresetID = try XCTUnwrap(state.activePresetID)

        state.values.opacity = 0.3
        XCTAssertEqual(try XCTUnwrap(state.presets.first?.values.opacity), 0.3, accuracy: 0.0001)

        state.clearActivePreset()
        XCTAssertNil(state.activePresetID)
        XCTAssertEqual(state.values.opacity, 0.8, accuracy: 0.0001)

        state.loadPreset(id: firstPresetID)
        XCTAssertEqual(state.values.opacity, 0.3, accuracy: 0.0001)

        state.deletePreset(id: firstPresetID)
        XCTAssertTrue(state.presets.isEmpty)
        XCTAssertNil(state.activePresetID)
        XCTAssertEqual(state.values.opacity, 0.8, accuracy: 0.0001)

        state.values.opacity = 0.6
        state.savePreset(named: "Hero")
        let activePresetID = try XCTUnwrap(state.activePresetID)
        state.values.opacity = 0.4

        state.clearActivePreset()
        state.values.opacity = 0.9
        state.savePreset(named: "Secondary")
        let secondaryPresetID = try XCTUnwrap(state.activePresetID)
        state.values.opacity = 0.2

        state.loadPreset(id: activePresetID)
        XCTAssertEqual(state.values.opacity, 0.4, accuracy: 0.0001)

        state.deletePreset(id: secondaryPresetID)
        XCTAssertEqual(state.activePresetID, activePresetID)
        XCTAssertEqual(state.values.opacity, 0.4, accuracy: 0.0001)
        XCTAssertEqual(state.presets.map(\.id), [activePresetID])
    }

    func testTransitionModeSwitchingProducesExpectedShapes() {
        let easing = DialTransition.spring(.time(duration: 0.45, bounce: 0.3)).switching(to: .easing)
        guard case let .easing(duration, bezier) = easing else {
            return XCTFail("Expected easing transition")
        }
        XCTAssertEqual(duration, 0.45, accuracy: 0.0001)
        XCTAssertEqual(bezier, .standard)

        let advanced = easing.switching(to: .advanced)
        guard case let .spring(spring) = advanced,
              case let .physics(stiffness, damping, mass) = spring else {
            return XCTFail("Expected advanced spring transition")
        }
        XCTAssertEqual(stiffness, 200, accuracy: 0.0001)
        XCTAssertEqual(damping, 25, accuracy: 0.0001)
        XCTAssertEqual(mass, 1, accuracy: 0.0001)
    }

    func testActionCallbacksUseStableNestedPaths() {
        var triggered: [String] = []
        let state = DialPanelState(
            name: "Preview",
            initial: DemoModel(),
            controls: DemoModel.controls,
            onAction: { triggered.append($0) }
        )

        let resolved = state.resolvedControls()
        guard case let .group(group) = resolved.last?.kind,
              case let .action(action) = group.children.last?.kind else {
            return XCTFail("Expected nested action")
        }

        action.trigger()
        XCTAssertEqual(triggered, ["motion.reset"])
    }

    func testConfigureChangingGroupCollapsedStateChangesResolvedIdentity() {
        let state = makeState()
        let initialID = state.resolvedControls().last?.id

        state.configure(
            controls: [
                .slider("opacity", keyPath: \.opacity, range: 0.0...1.0, step: 0.1),
                .toggle("enabled", keyPath: \.enabled),
                .text("title", keyPath: \.title, placeholder: "Title"),
                .color("accent", keyPath: \.accent),
                .select("variant", keyPath: \.variant, options: ["primary", "secondary"]),
                .group(
                    "motion",
                    collapsed: true,
                    children: [
                        .spring("spring", keyPath: \.spring),
                        .transition("transition", keyPath: \.transition),
                        .action("reset")
                    ]
                )
            ]
        )

        XCTAssertNotEqual(initialID, state.resolvedControls().last?.id)
    }

    func testAccordionStateSeedsFromDefaultAndRemembersUserChoice() {
        let panel = AnyDialPanelBox(id: UUID())

        XCTAssertFalse(panel.accordionExpanded(for: "motion|group|true", default: false))
        XCTAssertFalse(panel.accordionExpanded(for: "motion|group|true", default: true))

        panel.setAccordionExpanded(true, for: "motion|group|true")

        XCTAssertTrue(panel.accordionExpanded(for: "motion|group|true", default: false))
    }

    func testAccordionStatePrunesStaleIDs() {
        let panel = AnyDialPanelBox(id: UUID())

        XCTAssertFalse(panel.accordionExpanded(for: "motion|group|false", default: false))
        XCTAssertTrue(panel.accordionExpanded(for: "spring", default: true))

        panel.pruneAccordionExpanded(validIDs: Set(["spring"]))

        XCTAssertTrue(panel.accordionExpanded(for: "motion|group|false", default: true))
        XCTAssertTrue(panel.accordionExpanded(for: "spring", default: false))
    }

    func testCopyInstructionIncludesPromptAndJson() {
        let state = makeState()
        let text = state.copyInstructionText()

        XCTAssertTrue(text.contains("Update the DialKit configuration for \"Preview\""))
        XCTAssertTrue(text.contains("```json"))
        XCTAssertTrue(text.contains("\"title\""))
        XCTAssertTrue(text.contains("Apply these values as the new defaults"))
    }

    func testDialStepPrecisionSupportsFineGrainedSteps() {
        XCTAssertEqual(dialStepPrecision(1), 0)
        XCTAssertEqual(dialStepPrecision(0.1), 1)
        XCTAssertEqual(dialStepPrecision(0.005), 3)
        XCTAssertEqual(dialStepPrecision(0.000001), 6)
        XCTAssertEqual(dialFormattedNumber(0.125, step: 0.005), "0.125")
    }

    func testRemoteSnapshotIncludesCurrentControlValues() throws {
        let state = makeState()
        state.values.opacity = 0.7
        state.values.title = "Remote"

        let snapshot = DialStore.shared.remoteSnapshot(appName: "Demo App")

        XCTAssertEqual(snapshot.appName, "Demo App")
        let panel = try XCTUnwrap(snapshot.panels.first)
        XCTAssertEqual(panel.id, state.id)
        XCTAssertEqual(panel.name, "Preview")

        guard case let .slider(value, lowerBound, upperBound, step, unit) = panel.controls.first?.kind else {
            return XCTFail("Expected first control to be a slider")
        }

        XCTAssertEqual(value, 0.7, accuracy: 0.0001)
        XCTAssertEqual(lowerBound, 0)
        XCTAssertEqual(upperBound, 1)
        XCTAssertEqual(step, 0.1)
        XCTAssertNil(unit)

        guard case let .text(title, placeholder) = panel.controls[2].kind else {
            return XCTFail("Expected title control")
        }

        XCTAssertEqual(title, "Remote")
        XCTAssertEqual(placeholder, "Title")
    }

    func testRemoteControlUpdatesMutateBackingPanelState() {
        let state = makeState()

        XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "opacity", value: .number(0.86)))
        XCTAssertEqual(state.values.opacity, 0.9, accuracy: 0.0001)

        XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "enabled", value: .bool(false)))
        XCTAssertFalse(state.values.enabled)

        XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "title", value: .string("Updated")))
        XCTAssertEqual(state.values.title, "Updated")

        XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "accent", value: .string("#00FFAA")))
        XCTAssertEqual(state.values.accent, "#00FFAA")

        XCTAssertFalse(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "accent", value: .string("green")))
        XCTAssertEqual(state.values.accent, "#00FFAA")

        XCTAssertTrue(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "variant", value: .string("secondary")))
        XCTAssertEqual(state.values.variant, "secondary")

        XCTAssertFalse(DialStore.shared.setRemoteControlValue(panelID: state.id, path: "variant", value: .string("missing")))
        XCTAssertEqual(state.values.variant, "secondary")
    }

    func testRemoteActionsUseResolvedNestedPaths() {
        var triggered: [String] = []
        let state = DialPanelState(
            name: "Preview",
            initial: DemoModel(),
            controls: DemoModel.controls,
            onAction: { triggered.append($0) }
        )

        XCTAssertTrue(DialStore.shared.triggerRemoteAction(panelID: state.id, path: "motion.reset"))
        XCTAssertEqual(triggered, ["motion.reset"])
    }

    private func makeState() -> DialPanelState<DemoModel> {
        DialPanelState(name: "Preview", initial: DemoModel(), controls: DemoModel.controls)
    }
}

private extension DialKitCoreTests.DemoModel {
    static var controls: [DialControl<Self>] {
        [
            .slider("opacity", keyPath: \.opacity, range: 0.0...1.0, step: 0.1),
            .toggle("enabled", keyPath: \.enabled),
            .text("title", keyPath: \.title, placeholder: "Title"),
            .color("accent", keyPath: \.accent),
            .select("variant", keyPath: \.variant, options: ["primary", "secondary"]),
            .group(
                "motion",
                children: [
                    .spring("spring", keyPath: \.spring),
                    .transition("transition", keyPath: \.transition),
                    .action("reset")
                ]
            )
        ]
    }
}
