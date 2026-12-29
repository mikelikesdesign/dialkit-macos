import XCTest
import DialkitmacOSCore
@testable import DialkitmacOSApp

final class DialFillSelectionTests: XCTestCase {
    func testCSSValidationAndGradientUnits() {
        for input in ["rgb(0 1 2 3)", "rgb(0, 1, 2 / .5)", "hsl(30 1 0.5)",
                      "oklch(1, 0, 0)", "color(display-p3 1 0 0 /)", "rgb()"] {
            XCTAssertNil(DialFill(input), input)
        }
        let fill = DialFill("conic-gradient(from -100grad, #abc 0, #f00 0.5turn, transparent)")
        XCTAssertEqual(fill?.angle, 270)
        XCTAssertEqual(fill?.stops.map(\.position), [0, 0.5, 1])
        XCTAssertEqual(DialFill("radial-gradient(#fff, #000)")?.ellipse, true)
    }

    func testModeRoundTripRetainsShorthandAndSelectedStop() {
        let source = "linear-gradient(to right, #123, #ABC 45%, #fff)"
        var picker = DialFillSelection(source)
        picker.select(1)
        picker.switchMode(.solid)
        XCTAssertEqual(picker.css, "#ABC")
        picker.switchMode(.angular)
        picker.center = [12, 67]
        picker.switchMode(.linear)
        XCTAssertEqual(picker.css, source)
        picker.switchMode(.radial)
        XCTAssertEqual(picker.center, [12, 67])
        XCTAssertEqual(picker.selected, 1)
        XCTAssertEqual(picker.angle, 90)
    }

    func testNewGradientFadesSameColorAndRestoresSolidEdits() {
        var picker = DialFillSelection("#FF8000")
        picker.switchMode(.linear)
        XCTAssertEqual(picker.angle, 90)
        XCTAssertEqual(picker.fill.stops.last?.color, "#FF800000")
        picker.select(1)
        picker.switchMode(.solid)
        XCTAssertTrue(picker.accept("#123", allowGradient: true))
        picker.switchMode(.angular)
        XCTAssertEqual(picker.fill.stops.map(\.color), ["#FF8000", "#123"])
        var clear = DialFillSelection("transparent")
        clear.switchMode(.angular)
        XCTAssertEqual(clear.angle, 0)
        XCTAssertEqual(clear.fill.stops.last?.color, "#000000")
    }

    func testStopEditingAndGradientPaste() {
        var picker = DialFillSelection("linear-gradient(#fff, #000)")
        picker.select(1)
        XCTAssertTrue(picker.accept("oklch(0.7 0.2 40 / 0.5)", allowGradient: true))
        XCTAssertEqual(picker.format, .oklch)
        picker.setOpacity(0.3)
        XCTAssertEqual(picker.current, "oklch(0.7 0.2 40 / 0.3)")
        XCTAssertEqual(picker.fill.stops.first?.color, "#fff")
        let gradient = "radial-gradient(at 25% 40%, color(display-p3 1 0 0), transparent)"
        XCTAssertFalse(picker.accept(gradient, allowGradient: false))
        XCTAssertFalse(picker.accept("mistake", allowGradient: true))
        XCTAssertTrue(picker.accept(gradient, allowGradient: true))
        XCTAssertEqual(picker.css, gradient)
        XCTAssertEqual(picker.selected, 0)
        XCTAssertEqual(picker.format, .p3)
        XCTAssertTrue(picker.fill.ellipse)
        picker.select(1)
        XCTAssertEqual(picker.format, .hex)
    }

    func testPremultipliedInsertionAndBounds() {
        var picker = DialFillSelection("linear-gradient(#FF0000, transparent 70%, #123)")
        picker.insert()
        XCTAssertEqual(picker.selected, 1)
        XCTAssertEqual(picker.current, "#FF000080")
        XCTAssertEqual(picker.fill.stops[1].position, 0.35)
        picker.move(to: 1)
        XCTAssertEqual(picker.fill.stops[1].position, 0.7)
        picker.insert(at: 0.7)
        XCTAssertEqual(picker.current, "transparent")
        for _ in 0..<6 { picker.remove() }
        XCTAssertEqual(picker.fill.stops.count, 2)
        XCTAssertNotNil(DialFill(picker.css))
    }

    func testGamutMappingAndHueKeepFieldPosition() {
        var picker = DialFillSelection("color(display-p3 1 0 0)")
        let color = picker.color
        XCTAssertEqual(color.css(.p3), "color(display-p3 1 0 0)")
        picker.setFormat(.hex)
        XCTAssertLessThan(picker.color.chroma, color.chroma)
        XCTAssertEqual(picker.color.hue, color.hue)
        XCTAssertEqual(picker.color.lightness, color.lightness)
        picker.setField(saturation: 0.62, lightness: 0.48)
        picker.setHue(260)
        XCTAssertEqual(picker.saturation, 0.62)
        XCTAssertEqual(picker.color.lightness, 0.48)
        picker.setField(saturation: 0.85, lightness: 1)
        picker.setHue(30)
        XCTAssertEqual(picker.saturation, 0.85)
        XCTAssertEqual(picker.current, "#FFFFFF")
    }
}
