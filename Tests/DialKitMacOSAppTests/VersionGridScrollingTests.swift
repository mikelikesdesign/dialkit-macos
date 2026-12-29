import AppKit
import SwiftUI
import XCTest
@testable import DialkitmacOSApp

@MainActor
final class VersionGridScrollingTests: XCTestCase {
    private final class ParentScroll: NSScrollView {
        var receivedWheelEvents = 0
        override func scrollWheel(with event: NSEvent) { receivedWheelEvents += 1; super.scrollWheel(with: event) }
    }
    private final class Document: NSView { override var isFlipped: Bool { true } }

    func testWheelScrollStaysInStripAtBothEdgesAndWithNoOverflow() throws {
        let outer = ParentScroll(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        let outerDocument = Document(frame: CGRect(x: 0, y: 0, width: 400, height: 1500))
        outer.documentView = outerDocument
        let strip = VersionStripScrollView(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        strip.documentView = Document()
        outerDocument.addSubview(strip)
        strip.nextResponder = outer
        strip.update(documentWidth: 500, selectedID: "base", selectedRect: .zero)
        strip.layoutSubtreeIfNeeded()
        let outerOrigin = outer.contentView.bounds.origin
        strip.scrollWheel(with: try wheel(-80, horizontal: true))
        XCTAssertEqual(strip.contentView.bounds.minX, 80, accuracy: 0.1)
        // Momentum uses the same path; neither edge forwards to the parent.
        strip.scrollWheel(with: try wheel(-2000, momentum: true))
        XCTAssertEqual(strip.contentView.bounds.minX, 380, accuracy: 0.1)
        strip.scrollWheel(with: try wheel(-80, momentum: true))
        strip.scrollWheel(with: try wheel(2000))
        XCTAssertEqual(strip.contentView.bounds.minX, 0, accuracy: 0.1)
        strip.scrollWheel(with: try wheel(80))
        strip.update(documentWidth: 60, selectedID: "base", selectedRect: .zero)
        strip.layoutSubtreeIfNeeded()
        strip.scrollWheel(with: try wheel(-80, horizontal: true))
        XCTAssertEqual(strip.contentView.bounds.minX, 0, accuracy: 0.1)
        XCTAssertEqual(outer.receivedWheelEvents, 0)
        XCTAssertEqual(outer.contentView.bounds.origin, outerOrigin)
    }

    func testSelectionRevealPreservesManualScrollAndClampsAfterDeletion() throws {
        let strip = VersionStripScrollView(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        strip.documentView = Document()
        let selected = CGRect(x: 400, y: 0, width: 80, height: 100)
        strip.update(documentWidth: 500, selectedID: "saved", selectedRect: selected)
        strip.layoutSubtreeIfNeeded()
        XCTAssertEqual(strip.contentView.bounds.minX, 360, accuracy: 0.1)
        strip.scrollWheel(with: try wheel(80))
        strip.update(documentWidth: 500, selectedID: "saved", selectedRect: selected)
        strip.layoutSubtreeIfNeeded()
        XCTAssertEqual(strip.contentView.bounds.minX, 280, accuracy: 0.1)
        strip.update(documentWidth: 160, selectedID: "saved", selectedRect: selected)
        strip.layoutSubtreeIfNeeded()
        XCTAssertEqual(strip.contentView.bounds.minX, 40, accuracy: 0.1)
        strip.update(documentWidth: 160, selectedID: "base", selectedRect: CGRect(x: 2, y: 0, width: 80, height: 100))
        strip.layoutSubtreeIfNeeded()
        XCTAssertEqual(strip.contentView.bounds.minX, 2, accuracy: 0.1)
    }

    // These events are delivered directly to the test view, never posted to the OS.
    private func wheel(_ delta: Int32, horizontal: Bool = false, momentum: Bool = false) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                        wheelCount: 2, wheel1: horizontal ? 0 : delta, wheel2: horizontal ? delta : 0, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if momentum { event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }
}
