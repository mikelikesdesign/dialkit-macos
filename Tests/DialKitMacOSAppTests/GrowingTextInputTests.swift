import AppKit
import XCTest
@testable import DialkitmacOSApp

@MainActor
final class GrowingTextInputTests: XCTestCase {
    func testClickAwayBlursButClicksInsideKeepEditing() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = GrowingTextScrollView(frame: NSRect(x: 20, y: 20, width: 220, height: 90))
        try XCTUnwrap(window.contentView).addSubview(scroll)
        scroll.editor.string = "Keep this draft"
        scroll.layout()
        var focusChanges: [Bool] = []
        scroll.editor.focusChanged = { focusChanges.append($0) }
        XCTAssertTrue(window.makeFirstResponder(scroll.editor))

        func click(_ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                            timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1))
        }
        scroll.editor.handleClickAway(try click(scroll.convert(CGPoint(x: 30, y: 30), to: nil)))
        XCTAssertTrue(window.firstResponder === scroll.editor)
        scroll.editor.handleClickAway(try click(CGPoint(x: 350, y: 250)))
        XCTAssertFalse(window.firstResponder === scroll.editor)
        XCTAssertEqual(focusChanges, [true, false])
        XCTAssertEqual(scroll.editor.string, "Keep this draft")

        XCTAssertTrue(window.makeFirstResponder(scroll.editor))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(window.firstResponder === scroll.editor)
        XCTAssertEqual(focusChanges, [true, false, true, false])
    }

    func testTextHeightTracksWrappingNewlinesAndEmptyContent() {
        XCTAssertEqual(GrowingTextMetrics.height("", width: 200), 18)
        XCTAssertEqual(GrowingTextMetrics.height("Short", width: 200), 18)
        XCTAssertEqual(GrowingTextMetrics.height("One\nTwo\n", width: 200), 54)
        let long = String(repeating: "A longer subtitle with words to wrap. ", count: 5)
        XCTAssertGreaterThan(GrowingTextMetrics.height(long, width: 100), GrowingTextMetrics.height(long, width: 300))
    }

    func testTextOverflowScrollsAndClampsWhenContentShrinks() throws {
        let scroll = GrowingTextScrollView(frame: NSRect(x: 0, y: 0, width: 220, height: 90))
        scroll.editor.string = (1...8).map { "Line \($0)" }.joined(separator: "\n")
        scroll.layout()
        let limit = scroll.editor.frame.height - scroll.contentSize.height
        XCTAssertGreaterThan(limit, 0)
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -1000, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        scroll.scrollWheel(with: event)
        XCTAssertEqual(scroll.contentView.bounds.minY, limit, accuracy: 0.1)
        scroll.scrollWheel(with: event)
        XCTAssertEqual(scroll.contentView.bounds.minY, limit, accuracy: 0.1)
        scroll.editor.string = "Short"
        scroll.layout()
        XCTAssertEqual(scroll.contentView.bounds.minY, 0)
    }
}
