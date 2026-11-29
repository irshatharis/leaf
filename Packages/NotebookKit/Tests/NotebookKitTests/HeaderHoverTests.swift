#if os(macOS)
import AppKit
import XCTest
@testable import NotebookKit

/// Show on Hover: the header comes in at the window's top edge, anywhere along it, and goes a moment after the pointer
/// leaves it, but not while a menu or popover from it is out.
@MainActor
final class HeaderHoverTests: XCTestCase {
    private let grace: TimeInterval = 0.05

    private func settle() async throws {
        try await Task.sleep(for: .seconds(grace * 4))
    }

    func testTheTopEdgeShowsTheHeaderAndTheRestOfTheStripDoesNot() {
        let hover = HeaderHover(grace: grace)
        hover.moved(fromTop: 30)
        XCTAssertFalse(hover.isShown, "the pointer over the toolbar's place, short of the edge, leaves the page clean")
        hover.moved(fromTop: 2)
        XCTAssertTrue(hover.isShown)
    }

    func testAFlickPastTheTopEdgeShowsTheHeader() {
        let hover = HeaderHover(grace: grace)
        hover.moved(fromTop: 20)
        hover.exited(fromTop: -3)
        XCTAssertTrue(hover.isShown, "the last move skipped the edge and left the window through its top")
    }

    func testLeavingDownwardsHidesItAfterAMoment() async throws {
        let hover = HeaderHover(grace: grace)
        var changes: [Bool] = []
        hover.onChange = { changes.append($0) }
        hover.moved(fromTop: 0)
        hover.exited(fromTop: hover.zoneHeight + 1)
        XCTAssertTrue(hover.isShown, "not at once, so it doesn't flicker")
        try await settle()
        XCTAssertFalse(hover.isShown)
        XCTAssertEqual(changes, [true, false])
    }

    func testComingBackInTimeKeepsIt() async throws {
        let hover = HeaderHover(grace: grace)
        hover.moved(fromTop: 0)
        hover.exited(fromTop: hover.zoneHeight + 1)
        hover.entered()
        hover.moved(fromTop: 40)
        try await settle()
        XCTAssertTrue(hover.isShown)
    }

    func testAMenuFromTheToolbarKeepsItUntilItCloses() async throws {
        let hover = HeaderHover(grace: grace)
        var menuOpen = true
        hover.holdsOpen = { menuOpen }
        hover.moved(fromTop: 0)
        hover.exited(fromTop: 200)
        try await settle()
        XCTAssertTrue(hover.isShown, "the pointer went down into the menu")
        menuOpen = false
        try await settle()
        XCTAssertFalse(hover.isShown)
    }

    func testThePointerBackOverTheHeaderKeepsItThoughNoEventSaidSo() async throws {
        let hover = HeaderHover(grace: grace)
        var pointer: CGFloat = 200
        hover.pointer = { pointer }
        hover.moved(fromTop: 0)
        hover.exited(fromTop: 200)
        pointer = 20
        try await settle()
        XCTAssertTrue(hover.isShown)
    }

    func testResetHidesItAtOnce() {
        let hover = HeaderHover(grace: grace)
        hover.moved(fromTop: 0)
        hover.reset()
        XCTAssertFalse(hover.isShown)
    }

    /// The strip is one tracking area across the whole width of the window's top, over the sidebar and the note alike,
    /// whatever the views under it are.
    func testTheStripSpansTheWindowsTopEdge() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.contentView = content
        let zone = HeaderZoneView(frame: content.bounds)
        content.addSubview(zone)
        zone.mode = .onHover
        zone.updateTrackingAreas()

        let area = try XCTUnwrap(zone.trackingAreas.first)
        XCTAssertEqual(zone.trackingAreas.count, 1)
        let rect = zone.convert(area.rect, to: nil)
        let height = window.contentView!.bounds.height
        XCTAssertEqual(rect.maxY, height, "at the top edge")
        XCTAssertEqual(rect.height, zone.hover.zoneHeight)
        XCTAssertEqual(rect.minX, 0)
        XCTAssertEqual(rect.width, 900, "the full width")
        XCTAssertTrue(area.options.contains(.activeAlways), "also while another app is in front")

        zone.mode = .always
        XCTAssertTrue(zone.trackingAreas.isEmpty, "nothing to watch with the header always shown")
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}
#endif
