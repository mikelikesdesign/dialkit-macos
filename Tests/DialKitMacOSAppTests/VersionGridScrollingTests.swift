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

    func testWheelScrollStaysInGridAtBothEdgesAndWithNoOverflow() throws {
        let outer = ParentScroll(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        let outerDocument = Document(frame: CGRect(x: 0, y: 0, width: 400, height: 1500))
        outer.documentView = outerDocument
        let grid = VersionGridScrollView(frame: CGRect(x: 0, y: 0, width: 350, height: 120))
        grid.documentView = Document()
        outerDocument.addSubview(grid)
        grid.nextResponder = outer
        grid.update(documentHeight: 500, selectedID: "base", selectedRect: .zero)
        grid.layoutSubtreeIfNeeded()
        let outerOrigin = outer.contentView.bounds.origin
        grid.scrollWheel(with: try wheel(-80))
        XCTAssertEqual(grid.contentView.bounds.minY, 80, accuracy: 0.1)
        // Momentum uses the same path; neither edge forwards to the parent.
        grid.scrollWheel(with: try wheel(-2000, momentum: true))
        XCTAssertEqual(grid.contentView.bounds.minY, 380, accuracy: 0.1)
        grid.scrollWheel(with: try wheel(-80, momentum: true))
        grid.scrollWheel(with: try wheel(2000))
        XCTAssertEqual(grid.contentView.bounds.minY, 0, accuracy: 0.1)
        grid.scrollWheel(with: try wheel(80))
        grid.update(documentHeight: 60, selectedID: "base", selectedRect: .zero)
        grid.layoutSubtreeIfNeeded()
        grid.scrollWheel(with: try wheel(-80))
        XCTAssertEqual(grid.contentView.bounds.minY, 0, accuracy: 0.1)
        XCTAssertEqual(outer.receivedWheelEvents, 0)
        XCTAssertEqual(outer.contentView.bounds.origin, outerOrigin)
    }

    func testSelectionRevealPreservesManualScrollAndClampsAfterDeletion() throws {
        let grid = VersionGridScrollView(frame: CGRect(x: 0, y: 0, width: 350, height: 120))
        grid.documentView = Document()
        let selected = CGRect(x: 0, y: 400, width: 100, height: 80)
        grid.update(documentHeight: 500, selectedID: "saved", selectedRect: selected)
        grid.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.contentView.bounds.minY, 360, accuracy: 0.1)
        grid.scrollWheel(with: try wheel(80))
        grid.update(documentHeight: 500, selectedID: "saved", selectedRect: selected)
        grid.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.contentView.bounds.minY, 280, accuracy: 0.1)
        grid.update(documentHeight: 160, selectedID: "saved", selectedRect: selected)
        grid.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.contentView.bounds.minY, 40, accuracy: 0.1)
        grid.update(documentHeight: 160, selectedID: "base", selectedRect: CGRect(x: 0, y: 2, width: 100, height: 80))
        grid.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.contentView.bounds.minY, 2, accuracy: 0.1)
    }

    // These events are delivered directly to the test view, never posted to the OS.
    private func wheel(_ delta: Int32, momentum: Bool = false) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                        wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if momentum { event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }
}
