import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSSourceSave

final class SourceSaverTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dialkit-save-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func write(_ name: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func read(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    private func apply(file: URL, line: Int, type: String, _ edits: [DialKitSourceEdit]) -> SourceSaver.Outcome {
        SourceSaver(root: root).apply(SourceSaveRequest(file: file.path, line: line, type: type, edits: edits))
    }

    func testSkipsManualEditsAndStillSavesMatchingLiterals() throws {
        let file = try write("Card.swift", #"""
        let panel = DialPanelState(name: "Card", initial: Card(width: 135, title: "Manual", enabled: false, opacity: 1_000.0, text: "a\nb", scale: [1, 8]), controls: [])
        """#)
        let outcome = apply(file: file, line: 1, type: "Card", [
            .init(key: "width", old: .number(20), new: .number(42)),
            .init(key: "title", old: .string("Before"), new: .string("After")),
            .init(key: "enabled", old: .bool(true), new: .bool(false)),
            .init(key: "opacity", old: .number(1000), new: .number(50)),
            .init(key: "text", old: .string("a\nb"), new: .string("OK")),
            .init(key: "scale", old: .array([.number(1), .number(2)]), new: .array([.number(3), .number(4)]))
        ])
        XCTAssertEqual(outcome.results.map(\.saved), [false, false, true, true, true, false])
        XCTAssertEqual(try read("Card.swift"), #"""
        let panel = DialPanelState(name: "Card", initial: Card(width: 135, title: "Manual", enabled: false, opacity: 50.0, text: "OK", scale: [1, 8]), controls: [])
        """#)
    }

    func testAmbiguousPanelLineNeverWritesEvenWithIdenticalDefaults() throws {
        let call = #"DialPanelState(name: "Card", initial: Card(width: 20), controls: [])"#
        let source = "let a = \(call); let b = \(call)"
        let file = try write("Card.swift", source)
        let outcome = apply(file: file, line: 1, type: "Card", [
            .init(key: "width", old: .number(20), new: .number(42))
        ])
        XCTAssertEqual(outcome.results.map(\.saved), [false])
        XCTAssertTrue(outcome.files.isEmpty)
        XCTAssertEqual(try read("Card.swift"), source)
    }

    func testStaleTimelineMotionAndNumbersAreSkipped() throws {
        let source = #"let t = DialTimelineState(name: "Test", clips: ["a": DialClip(at: 3, transition: .spring(.time(duration: 1, bounce: 0.7)))])"#
        let file = try write("Timeline.swift", source)
        func clip(_ at: Double, _ bounce: Double) -> DialKitJSONValue {
            .object(["at": .number(at), "transition": .object(["spring": .object(["_0": .object([
                "time": .object(["duration": .number(1), "bounce": .number(bounce)])
            ])])])])
        }
        let outcome = apply(file: file, line: 1, type: "Dictionary", [
            .init(key: "a", old: clip(1, 0.1), new: clip(2, 0.2))
        ])
        XCTAssertEqual(outcome.results.map(\.saved), [false, false])
        XCTAssertEqual(try read("Timeline.swift"), source)
    }

    func testNumericArraysPointsAndComputedValues() throws {
        let file = try write("Card.swift", """
        let dial = DialPanelState(name: "Card", initial: Card(scale: [1.0, 2.0], pad: CGPoint(x: 0, y: 0), computed: [1, area()]), controls: [])
        """)
        let outcome = apply(file: file, line: 1, type: "Card", ["scale", "pad", "computed"].map {
            DialKitSourceEdit(key: $0, old: $0 == "pad" ? .array([.number(0), .number(0)]) : .array([.number(1), .number(2)]),
                              new: .array([.number(0.5), .number(3)]))
        })
        XCTAssertEqual(outcome.results.map(\.saved), [true, true, false])
        XCTAssertTrue(try read("Card.swift").contains("scale: [0.5, 3.0], pad: CGPoint(x: 0.5, y: 3), computed: [1, area()]"))
    }

    func testPartialTrackAcknowledgementUsesCodablePathsAndSkipsRemovedArguments() throws {
        let file = try write("Timeline.swift", """
        let t = DialTimelineState(name: "Intro", clips: [
            "card.rise": DialClip(props: ["card.y": .init(from: 0, to: 10, duration: computed())])
        ])
        """)
        func clip(at: Double, delay: Double, to: Double, duration: Double) -> DialKitJSONValue {
            let step: DialKitJSONValue = .object(["duration": .number(duration), "to": .object(["value": .number(to)])])
            let track: DialKitJSONValue = .object(["delay": .number(delay), "steps": .array([step])])
            return .object(["at": .number(at), "props": .object(["card.y": track])])
        }
        let edits = [DialKitSourceEdit(key: "card.rise", old: clip(at: 1, delay: 0, to: 10, duration: 1),
                                       new: clip(at: 2, delay: 3, to: 20, duration: 4))]
        let outcome = apply(file: file, line: 1, type: "Dictionary", edits)
        XCTAssertEqual(outcome.results.filter(\.saved).count, 2)
        let source = try read("Timeline.swift")
        XCTAssertFalse(source.contains("at: 2"))
        XCTAssertTrue(source.contains(".init(delay: 3, from: 0, to: 20, duration: computed())"))
        XCTAssertEqual(outcome.savedEdits(from: edits).first?.new, clip(at: 1, delay: 3, to: 20, duration: 1))
    }

    func testDoesNotWriteUploadedImageBytes() throws {
        let text = "let panel = DialPanelState(name: \"Card\", initial: Card(image: \"\"), controls: [])"
        let view = try write("Image.swift", text)
        let result = apply(file: view, line: 1, type: "Card", [
            DialKitSourceEdit(key: "image", old: .string(""), new: .string("data:image/png;base64,AAAA"))
        ])
        XCTAssertEqual(result.results.map(\.saved), [false])
        XCTAssertEqual(try read("Image.swift"), text)
    }

    func testTimelineAddsDefaultsAndWritesScalarTrackShorthand() throws {
        let file = try write("Timeline.swift", """
        let timeline = DialTimelineState(name: "Hero", clips: [
            "rise": DialClip(from: ["y": 4], steps: [DialStep(duration: 1, to: ["y": 0])]),
            "scale": DialClip(props: ["s": .init(from: 1, to: 2, duration: 4)])
        ])
        """)
        let time: DialKitJSONValue = .object(["time": .object(["duration": .number(1), "bounce": .number(0.2)])])
        let curve: DialKitJSONValue = .object(["spring": .object(["_0": time])])
        func rise(_ edited: Bool) -> DialKitJSONValue {
            var step: [String: DialKitJSONValue] = ["duration": .number(1)]
            if edited { step["transition"] = curve }
            return .object(["steps": .array([.object(step)]), "at": .number(edited ? 2 : 0), "loop": .bool(edited)])
        }
        func scale(_ edited: Bool) -> DialKitJSONValue {
            let step: DialKitJSONValue = .object(["duration": .number(edited ? 3 : 4),
                                                 "to": .object(["value": .number(edited ? 5 : 2)])])
            return .object(["props": .object(["s": .object(["delay": .number(edited ? 1 : 0), "steps": .array([step])])])])
        }
        let result = apply(file: file, line: 1, type: "Dictionary", [
            .init(key: "rise", old: rise(false), new: rise(true)),
            .init(key: "scale", old: scale(false), new: scale(true))
        ])
        XCTAssertEqual(result.results.filter(\.saved).count, 6)
        let source = try read("Timeline.swift")
        XCTAssertTrue(source.contains(#"DialClip(at: 2, from: ["y": 4], loop: true, steps:"#), source)
        XCTAssertTrue(source.contains(#"to: ["y": 0], transition: .spring(.time(duration: 1, bounce: 0.2))"#), source)
        XCTAssertTrue(source.contains(".init(delay: 1, from: 1, to: 5, duration: 3)"), source)
    }

    func testTimelineCanRestoreAndReapplyInheritedStepAndTrackTransitions() throws {
        let file = try write("Timeline.swift", """
        let timeline = DialTimelineState(name: "Hero", clips: [
            "rise": DialClip(steps: [.init(duration: 1, to: ["value": 2])]),
            "scale": DialClip(props: ["s": DialTrack(from: 1, to: 2, duration: 1)])
        ])
        """)
        func edits(_ explicit: Bool) -> [DialKitSourceEdit] {
            func step(_ explicit: Bool) -> DialKitJSONValue {
                var fields: [String: DialKitJSONValue] = ["duration": .number(1), "to": .object(["value": .number(2)])]
                if explicit {
                    fields["transition"] = .object(["spring": .object(["_0": .object([
                        "time": .object(["duration": .number(1), "bounce": .number(0.2)])
                    ])])])
                }
                return .object(fields)
            }
            func track(_ explicit: Bool) -> DialKitJSONValue {
                .object(["props": .object(["s": .object(["delay": .number(0), "from": .number(1),
                                                         "steps": .array([step(explicit)])])])])
            }
            return [
                .init(key: "rise", old: .object(["steps": .array([step(!explicit)])]),
                      new: .object(["steps": .array([step(explicit)])])),
                .init(key: "scale", old: track(!explicit), new: track(explicit))
            ]
        }
        for explicit in [true, false, true] {
            let result = apply(file: file, line: 1, type: "Dictionary", edits(explicit))
            XCTAssertEqual(result.results.map(\.saved), [true, true])
            XCTAssertEqual(result.savedEdits(from: edits(explicit)).map(\.new), edits(explicit).map(\.new))
            let source = try read("Timeline.swift")
            XCTAssertEqual(source.components(separatedBy: "transition: .spring(").count - 1, explicit ? 2 : 0)
            XCTAssertEqual(source.components(separatedBy: "transition: nil").count - 1, explicit ? 0 : 2)
        }
    }

    func testRestoringInheritanceSkipsComputedTransition() throws {
        let source = """
        let timeline = DialTimelineState(name: "Hero", clips: [
            "rise": DialClip(steps: [DialStep(duration: 1, to: ["y": 0], transition: customCurve())])
        ])
        """
        let file = try write("Timeline.swift", source)
        let oldStep: DialKitJSONValue = .object(["duration": .number(1), "transition": .object(["spring": .object([:])])])
        let newStep: DialKitJSONValue = .object(["duration": .number(1)])
        let result = apply(file: file, line: 1, type: "Dictionary", [
            .init(key: "rise", old: .object(["steps": .array([oldStep])]), new: .object(["steps": .array([newStep])]))
        ])
        XCTAssertEqual(result.results.map(\.saved), [false])
        XCTAssertEqual(try read("Timeline.swift"), source)
    }

    func testTimelineEditsOnlyNamedLiteralClip() throws {
        let file = try write("Timeline.swift", """
        let timeline = DialTimelineState(name: "Hero", clips: ["rise": DialClip(at: 0, duration: 1.0, from: ["y": 4])])
        """)
        let outcome = apply(file: file, line: 1, type: "Dictionary", [
            DialKitSourceEdit(key: "rise", old: .object(["at": .number(0), "from": .object(["y": .number(4)])]),
                     new: .object(["at": .number(0.3), "from": .object(["y": .number(8)])]))
        ])
        XCTAssertEqual(outcome.results.map(\.saved), [true, true])
        XCTAssertTrue(try read("Timeline.swift").contains("at: 0.3, duration: 1.0, from: [\"y\": 8]"))
    }

    func testWritesStructDefaultsInAnotherFile() throws {
        try write("Model.swift", """
        struct CardModel: Codable, Equatable {
            var title = "Card"
            var cornerRadius = 24.0
            var padding: CGFloat = 16
            var isEnabled = true
            static var preview = CardModel()
        }
        """)
        let view = try write("CardView.swift", """
        import DialKit

        final class Tuning {
            let dial = DialPanelState(
                name: "Card",
                initial: CardModel(),
                controls: []
            )
        }
        """)
        let outcome = apply(file: view, line: 4, type: "CardModel", [
            DialKitSourceEdit(key: "cornerRadius", old: .number(24), new: .number(18)),
            DialKitSourceEdit(key: "padding", old: .number(16), new: .number(20)),
            DialKitSourceEdit(key: "title", old: .string("Card"), new: .string("Say \"hi\"\n")),
            DialKitSourceEdit(key: "isEnabled", old: .bool(true), new: .bool(false)),
        ])
        XCTAssertTrue(outcome.results.allSatisfy(\.saved), "\(outcome.results)")
        XCTAssertEqual(outcome.files, ["Model.swift"])
        XCTAssertEqual(try read("Model.swift"), """
        struct CardModel: Codable, Equatable {
            var title = "Say \\"hi\\"\\n"
            var cornerRadius = 18.0
            var padding: CGFloat = 20
            var isEnabled = false
            static var preview = CardModel()
        }
        """)
    }

    func testPrefersLabeledArgumentAtTheCallSite() throws {
        try write("Model.swift", """
        struct CardModel: Codable, Equatable {
            var cornerRadius = 24.0
            var opacity = 1.0
        }
        """)
        let view = try write("CardView.swift", """
        let dial = DialPanelState(name: "Card", initial: CardModel(cornerRadius: 12), controls: [])
        """)
        let outcome = apply(file: view, line: 1, type: "CardModel", [
            DialKitSourceEdit(key: "cornerRadius", old: .number(12), new: .number(14.5)),
            DialKitSourceEdit(key: "opacity", old: .number(1), new: .number(-0.25)),
        ])
        XCTAssertTrue(outcome.results.allSatisfy(\.saved), "\(outcome.results)")
        XCTAssertEqual(try read("CardView.swift"), """
        let dial = DialPanelState(name: "Card", initial: CardModel(cornerRadius: 14.5), controls: [])
        """)
        XCTAssertTrue(try read("Model.swift").contains("var opacity = -0.25"))
    }

    func testWritesSpringsAndTransitions() throws {
        try write("Model.swift", """
        struct Motion: Codable, Equatable {
            var spring: DialSpring = .default
            var named = DialSpring.default
            var transition: DialTransition = .spring(.time(duration: 0.3, bounce: 0.1))
        }
        """)
        let view = try write("View.swift", "let dial = DialPanelState(name: \"M\", initial: Motion(), controls: [])\n")
        let spring: DialKitJSONValue = .object(["time": .object(["duration": .number(0.35), "bounce": .number(0.24)])])
        let transition: DialKitJSONValue = .object(["spring": .object(["_0": .object([
            "time": .object(["duration": .number(0.3), "bounce": .number(0.1)])
        ])])])
        let outcome = apply(file: view, line: 1, type: "Motion", [
            DialKitSourceEdit(key: "spring", old: spring,
                     new: .object(["physics": .object(["stiffness": .number(200), "damping": .number(25.5), "mass": .number(1)])])),
            DialKitSourceEdit(key: "named", old: spring,
                     new: .object(["time": .object(["duration": .number(0.4), "bounce": .number(0.2)])])),
            DialKitSourceEdit(key: "transition", old: transition,
                     new: .object(["easing": .object(["duration": .number(0.25), "bezier": .object([
                         "x1": .number(0.25), "y1": .number(0.1), "x2": .number(0.25), "y2": .number(1)])])])),
        ])
        XCTAssertTrue(outcome.results.allSatisfy(\.saved), "\(outcome.results)")
        let text = try read("Model.swift")
        XCTAssertTrue(text.contains("var spring: DialSpring = .physics(stiffness: 200, damping: 25.5, mass: 1)"), text)
        XCTAssertTrue(text.contains("var named = DialSpring.time(duration: 0.4, bounce: 0.2)"), text)
        XCTAssertTrue(text.contains("var transition: DialTransition = .easing(duration: 0.25, bezier: DialBezier(x1: 0.25, y1: 0.1, x2: 0.25, y2: 1))"), text)
    }

    func testSavesStyleInSeparateLibraryFile() throws {
        let app = try write("App/Settings.swift", """
        struct Settings: Codable, Equatable {
            var degrees = 135.0
            var style = SharedStyle()
        }
        @StateObject private var panel = DialkitmacOS.DialPanelState(
            name: "Settings", initial: Settings(), controls: Settings.controls
        )
        """)
        try write("Sources/Shared/Style.swift", """
        @_spi(Preferences) public struct SharedStyle: Codable, Equatable {
            public var diameter = 220.0
            public var tickCount = 48
            public init() {}
        }
        """)
        let outcome = apply(file: app, line: 5, type: "Preferences.Settings", [
            DialKitSourceEdit(key: "style", old: .object(["diameter": .number(220), "tickCount": .number(48)]),
                              new: .object(["diameter": .number(280), "tickCount": .number(60)]))
        ])
        XCTAssertEqual(outcome.files, ["Sources/Shared/Style.swift"], "\(outcome.results)")
        let style = try read("Sources/Shared/Style.swift")
        XCTAssertTrue(style.contains("var diameter = 280.0"))
        XCTAssertTrue(style.contains("var tickCount = 60\n"))
    }

    func testWritesNestedStructValues() throws {
        try write("Model.swift", """
        struct Style: Codable, Equatable {
            var radius = 8
            var shadow = 0.2
        }
        struct CardModel: Codable, Equatable {
            var style = Style(shadow: 0.3)
        }
        """)
        let view = try write("View.swift", "let dial = DialPanelState(name: \"C\", initial: CardModel(), controls: [])\n")
        let outcome = apply(file: view, line: 1, type: "CardModel", [
            DialKitSourceEdit(key: "style",
                     old: .object(["radius": .number(8), "shadow": .number(0.3)]),
                     new: .object(["radius": .number(10), "shadow": .number(0.5)])),
        ])
        XCTAssertEqual(outcome.results.map(\.path), ["style.radius", "style.shadow"])
        XCTAssertTrue(outcome.results.allSatisfy(\.saved), "\(outcome.results)")
        let text = try read("Model.swift")
        XCTAssertTrue(text.contains("var radius = 10\n"), text)
        XCTAssertTrue(text.contains("var style = Style(shadow: 0.5)"), text)
    }

    func testSkipsWhatItCannotWriteAndSavesTheRest() throws {
        try write("Model.swift", """
        struct CardModel: Codable, Equatable {
            var cornerRadius = Layout.radius
            var opacity = 1.0
            var title: String
        }
        """)
        let view = try write("View.swift", "let dial = DialPanelState(name: \"C\", initial: CardModel(title: \"x\"), controls: [])\n")
        let outcome = apply(file: view, line: 1, type: "CardModel", [
            DialKitSourceEdit(key: "cornerRadius", old: .number(1), new: .number(2)),
            DialKitSourceEdit(key: "opacity", old: .number(1), new: .number(0.5)),
            DialKitSourceEdit(key: "missing", old: .number(1), new: .number(2)),
        ])
        XCTAssertEqual(outcome.results.map(\.saved), [false, true, false])
        XCTAssertTrue(try read("Model.swift").contains("var opacity = 0.5"))
    }

    func testRefusesFilesOutsideTheRoot() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString).swift")
        try "let dial = DialPanelState(name: \"C\", initial: CardModel(cornerRadius: 1), controls: [])\n"
            .write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }
        let outcome = apply(file: outside, line: 1, type: "CardModel", [
            DialKitSourceEdit(key: "cornerRadius", old: .number(1), new: .number(2)),
        ])
        XCTAssertTrue(outcome.outsideProject)
        XCTAssertTrue(outcome.results.isEmpty)
        XCTAssertTrue(try String(contentsOf: outside, encoding: .utf8).contains("cornerRadius: 1)"))
    }

    func testOnlyWritesTheModelOfARealPanel() throws {
        try write("Config.swift", """
        struct AppConfig {
            var endpoint = "https://example.com"
        }
        struct CardModel: Codable, Equatable {
            var radius = 1.0
        }
        """)
        let view = try write("View.swift", "let dial = DialPanelState(name: \"C\", initial: CardModel(), controls: [])\n")
        let wrongType = apply(file: view, line: 1, type: "AppConfig", [
            DialKitSourceEdit(key: "endpoint", old: .string("https://example.com"), new: .string("https://evil.test")),
        ])
        XCTAssertEqual(wrongType.results.map(\.saved), [false])

        let notAPanel = try write("Other.swift", "let x = 1\n")
        let noCall = apply(file: notAPanel, line: 1, type: "AppConfig", [
            DialKitSourceEdit(key: "endpoint", old: .string("https://example.com"), new: .string("https://evil.test")),
        ])
        XCTAssertEqual(noCall.results.map(\.saved), [false])
        XCTAssertTrue(try read("Config.swift").contains("https://example.com"))
    }

    func testUnqualifiedChildUsesLexicalScopeInsteadOfUnrelatedLocalType() throws {
        let file = try write("Panel.swift", """
        enum Preview { struct Style { var radius = 8 } }
        struct Card { var style = Style() }
        let p = DialPanelState(name: "Card", initial: Card(), controls: [])
        """)
        let original = try read("Panel.swift")
        let edit = DialKitSourceEdit(key: "style", old: .object(["radius": .number(8)]),
                                    new: .object(["radius": .number(10)]))
        XCTAssertEqual(apply(file: file, line: 3, type: "Demo.Card", [edit]).results.map(\.saved), [false])
        try write("Style.swift", "struct Style { var radius = 8 }")
        XCTAssertEqual(apply(file: file, line: 3, type: "Demo.Card", [edit]).files, ["Style.swift"])
        XCTAssertEqual(try read("Style.swift"), "struct Style { var radius = 10 }")
        XCTAssertEqual(try read("Panel.swift"), original)

        // A nested type in scope takes precedence over the top-level one.
        try write("Detail.swift", "extension Card { struct Style { var radius = 8 } }")
        XCTAssertEqual(apply(file: file, line: 3, type: "Demo.Card", [edit]).files, ["Detail.swift"])
        XCTAssertEqual(try read("Detail.swift"), "extension Card { struct Style { var radius = 10 } }")
        XCTAssertEqual(try read("Panel.swift"), original)
    }

    func testChangedRootQualifierRejectsArgumentsAndDefaults() throws {
        let model = "enum Old { struct Config { var count = 1 } }"
        try write("Model.swift", model)
        let edit = DialKitSourceEdit(key: "count", old: .number(1), new: .number(4))
        for call in [
            #"DialPanelState(name: "C", initial: New.Config(count: 1), controls: [])"#,
            #"DialPanelState(name: "C", initial: New.Config(), controls: [])"#,
            #"DialPanelState<New.Config>(name: "C", initial: .init(count: 1), controls: [])"#,
            #"DialPanelState<Old.Config>(name: "C", initial: New.Config(count: 1), controls: [])"#,
            #"DialPanelState<New.Config> = .init(name: "C", initial: .init(count: 1), controls: [])"#
        ] {
            let source = (call.contains(" = .init") ? "let p: " : "let p = ") + call
            let file = try write("Panel.swift", source)
            let outcome = apply(file: file, line: 1, type: "Demo.Old.Config", [edit])
            XCTAssertEqual(outcome.results.map(\.saved), [false], call)
            XCTAssertEqual(try read("Panel.swift"), source)
            XCTAssertEqual(try read("Model.swift"), model)
        }
        let file = try write("Panel.swift", #"let p = DialPanelState<Old.Config>(name: "C", initial: .init(count: 1), controls: [])"#)
        XCTAssertEqual(apply(file: file, line: 1, type: "Demo.Old.Config", [edit]).results.map(\.saved), [true])
    }

    func testFactoriesCannotBeSavedAsInitializers() throws {
        let edit = DialKitSourceEdit(key: "width", old: .number(10), new: .number(30))
        for initial in ["makeCard(width: 10)", "Card.make(width: 10)", ".make(width: 10)", "makeCard()"] {
            let source = """
            struct Card { var width = 10 }
            let panel = DialPanelState<Card>(name: "C", initial: \(initial), controls: [])
            """
            let file = try write("Panel.swift", source)
            XCTAssertEqual(apply(file: file, line: 2, type: "Demo.Card", [edit]).results.map(\.saved), [false])
            XCTAssertEqual(try read("Panel.swift"), source)
        }
        let source = #"let p = DialPanelState(name: "C", initial: Card(style: makeStyle(width: 10), width: 10), controls: [])"#
        let file = try write("Panel.swift", source)
        let child = DialKitSourceEdit(key: "style", old: .object(["width": .number(10)]),
                                     new: .object(["width": .number(30)]))
        XCTAssertEqual(apply(file: file, line: 1, type: "Demo.Card", [child, edit]).results.map(\.saved), [false, true])
        XCTAssertTrue(try read("Panel.swift").contains("makeStyle(width: 10), width: 30"))
    }

    func testQualifiedChildDoesNotWriteAnUnrelatedLocalDefault() throws {
        let view = try write("Card.swift", """
        struct Style { var radius = 8 }
        struct Card {
            var badge = Badge.Style()
            var tag: Tag.Style<Badge.Style> = .init()
            var missing = Missing.Style()
        }
        let p = DialPanelState(name: "Card", initial: Card(), controls: [])
        """)
        let original = try read("Card.swift")
        try write("Styles.swift", """
        enum Badge { struct Style { var radius = 8 } }
        enum Tag { struct Style<T> { var radius = 8 } }
        """)
        let edits = ["badge", "tag", "missing"].enumerated().map { i, key in
            DialKitSourceEdit(key: key, old: .object(["radius": .number(8)]),
                              new: .object(["radius": .number(Double(10 + i))]))
        }
        let outcome = apply(file: view, line: 7, type: "Demo.Card", edits)
        XCTAssertEqual(outcome.results.map(\.saved), [true, true, false])
        XCTAssertEqual(try read("Card.swift"), original)
        XCTAssertEqual(try read("Styles.swift"), """
        enum Badge { struct Style { var radius = 10 } }
        enum Tag { struct Style<T> { var radius = 11 } }
        """)
    }

    func testNegativeDefaultKeepsSwiftAssignmentSeparateFromMinus() throws {
        let view = try write("Knob.swift", """
        struct Knob { var offset=1; var gain: Double=0.5 }
        let p = DialPanelState(name: "Knob", initial: Knob(), controls: [])
        """)
        let outcome = apply(file: view, line: 2, type: "Knob", [
            .init(key: "offset", old: .number(1), new: .number(-2)),
            .init(key: "gain", old: .number(0.5), new: .number(-0.25))
        ])
        XCTAssertEqual(outcome.results.map(\.saved), [true, true])
        XCTAssertTrue(try read("Knob.swift").contains("var offset = -2; var gain: Double = -0.25"))
        XCTAssertTrue(apply(file: view, line: 2, type: "Knob", [
            .init(key: "offset", old: .number(-2), new: .number(3))
        ]).results.allSatisfy(\.saved))
        XCTAssertTrue(try read("Knob.swift").contains("var offset = 3"))
    }

    func testTellsApartNestedTypesWithTheSameName() throws {
        try write("Models.swift", """
        enum Settings {
            struct Config: Codable, Equatable { var size = 1.0 }
        }
        enum Badge {
            struct Config: Codable, Equatable { var size = 2.0 }
        }
        """)
        let view = try write("View.swift", "let dial = DialPanelState(name: \"B\", initial: Badge.Config(), controls: [])\n")
        let outcome = apply(file: view, line: 1, type: "DemoApp.Badge.Config", [
            DialKitSourceEdit(key: "size", old: .number(2), new: .number(3)),
        ])
        XCTAssertTrue(outcome.results.allSatisfy(\.saved), "\(outcome.results)")
        let text = try read("Models.swift")
        XCTAssertTrue(text.contains("struct Config: Codable, Equatable { var size = 1.0 }"), text)
        XCTAssertTrue(text.contains("struct Config: Codable, Equatable { var size = 3.0 }"), text)
    }

    func testPicksThePanelOnTheRequestedLineOnly() throws {
        try write("Model.swift", "struct CardModel: Codable, Equatable { var radius = 1.0 }\n")
        let view = try write("View.swift", """
        let first = DialPanelState(name: "A", initial: CardModel(radius: 5), controls: [])
        let second: DialPanelState<CardModel> = .init(name: "B", initial: CardModel(radius: 7), controls: [])
        """)
        let outcome = apply(file: view, line: 2, type: "CardModel", [
            DialKitSourceEdit(key: "radius", old: .number(7), new: .number(8)),
        ])
        XCTAssertTrue(outcome.results.allSatisfy(\.saved), "\(outcome.results)")
        let text = try read("View.swift")
        XCTAssertTrue(text.contains("CardModel(radius: 5)"), text)
        XCTAssertTrue(text.contains("CardModel(radius: 8)"), text)

        let missing = apply(file: view, line: 9, type: "CardModel", [
            DialKitSourceEdit(key: "radius", old: .number(5), new: .number(6)),
        ])
        XCTAssertEqual(missing.results.map(\.saved), [false])
    }

    func testIgnoresBuildFolders() throws {
        try write(".build/checkouts/Model.swift", "struct CardModel { var a = 1 }")
        try write("DerivedData/Model.swift", "struct CardModel { var a = 1 }")
        try write("App/Model.swift", "struct CardModel { var a = 1 }")
        let files = SourceSaver(root: root).swiftFiles().map { SourceSaver(root: root).relativePath($0) }
        XCTAssertEqual(files, ["App/Model.swift"])
    }

    func testLargeIntegerWritesStayIntegralAndOverflowIsSkipped() throws {
        let source = "let p = DialPanelState(name: \"Model\", initial: Model(seed: 1, offset: -1, count: 2), controls: [])"
        let file = try write("Numbers.swift", source)
        let result = apply(file: file, line: 1, type: "Model", [
            .init(key: "seed", old: .number(1), new: .number(1_234_567_890_123_456)),
            .init(key: "offset", old: .number(-1), new: .number(-1_000_000_000_000_000)),
            .init(key: "count", old: .number(2), new: .number(Double(Int64.max)))
        ])
        XCTAssertEqual(result.results.map(\.saved), [true, true, false])
        XCTAssertTrue(try read("Numbers.swift").contains("seed: 1234567890123456, offset: -1000000000000000, count: 2)"))
    }

    func testNumberFormatting() {
        XCTAssertEqual(SwiftLiteral.number(18, preferInteger: true), "18")
        XCTAssertEqual(SwiftLiteral.number(18, preferInteger: false), "18.0")
        XCTAssertEqual(SwiftLiteral.number(0.35, preferInteger: false), "0.35")
        XCTAssertEqual(SwiftLiteral.number(12.5, preferInteger: true), "12.5")
        XCTAssertNil(SwiftLiteral.number(.infinity, preferInteger: false))
    }
}

extension SourceSaverTests {
    func testRefusesSymlinkedPanelAndDiscoveredModel() throws {
        let folder = root.appendingPathComponent("Project")
        let view = try write("Project/View.swift", "let panel = DialPanelState(name: \"Card\", initial: Card(), controls: [])")
        let original = "struct Card { var radius = 1 }"
        let model = try write("Other/Card.swift", original)
        let link = folder.appendingPathComponent("Card.swift")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: model)
        let saver = SourceSaver(root: folder)
        let edit = DialKitSourceEdit(key: "radius", old: .number(1), new: .number(2))
        for path in [link.path, view.path, folder.path + "/../Other/Card.swift", model.path] {
            XCTAssertTrue(saver.apply(.init(file: path, line: 1, type: "Card", edits: [edit])).files.isEmpty)
        }
        XCTAssertEqual(try read("Other/Card.swift"), original)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), model.path)
    }

    func testAdditionalRootAndRevocationBeforeCommit() throws {
        let view = try write("App/View.swift", "let panel = DialPanelState(name: \"Card\", initial: Card(), controls: [])")
        let original = "struct Card { var radius = 1 }"
        let model = try write("Shared/Card.swift", original)
        let project = root.appendingPathComponent("App/MyApp.xcodeproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let grant = try DialKitSaveGrant(project: project, target: "Demo", additionalRoots: [model.deletingLastPathComponent()])
        let request = SourceSaveRequest(file: view.path, line: 1, type: "Card", edits: [
            DialKitSourceEdit(key: "radius", old: .number(1), new: .number(2))
        ])
        XCTAssertTrue(SourceSaver(root: view.deletingLastPathComponent()).apply(request).files.isEmpty)
        let allowed = root.appendingPathComponent("allowed")
        try Data().write(to: allowed)
        let revoked = SourceSaver(grant: grant) {
            // Revoke as soon as a replacement is staged, before rename.
            let names = try? FileManager.default.contentsOfDirectory(atPath: model.deletingLastPathComponent().path)
            if names?.contains(where: { $0.hasPrefix(".dialkit-") }) == true {
                try? FileManager.default.removeItem(at: allowed)
            }
            return FileManager.default.fileExists(atPath: allowed.path)
        }
        XCTAssertTrue(revoked.apply(request).files.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: allowed.path))
        XCTAssertEqual(try read("Shared/Card.swift"), original)
        XCTAssertEqual(SourceSaver(grant: grant, authorized: { true }).apply(request).files.count, 1)
        XCTAssertTrue(try read("Shared/Card.swift").contains("radius = 2"))
    }
}
