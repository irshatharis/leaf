#if os(macOS)
import AppKit
import XCTest
@testable import NotebookKit

/// Show on Hover: the header comes in as soon as the pointer is anywhere over where it shows, the whole width of the
/// window from its top edge to the header's bottom, and goes a moment after the pointer leaves that, but not while a
/// menu or popover from it is out.
@MainActor
final class HeaderHoverTests: XCTestCase {
    private let grace: TimeInterval = 0.05

    private func settle() async throws {
        try await Task.sleep(for: .seconds(grace * 4))
    }

    private func makeHover(headerHeight: CGFloat = 52) -> HeaderHover {
        let hover = HeaderHover(grace: grace)
        hover.headerHeight = headerHeight
        return hover
    }

    func testThePointerAnywhereOverTheHeaderShowsIt() {
        for y: CGFloat in [0, 2, 30, 52] {
            let hover = makeHover()
            hover.moved(fromTop: y)
            XCTAssertTrue(hover.isShown, "\(y) pt from the top is over the header")
        }
        let below = makeHover()
        below.moved(fromTop: 53)
        XCTAssertFalse(below.isShown, "below the header the page stays clean")
    }

    func testComingInFromBelowShowsItAtOnce() {
        let hover = makeHover()
        hover.entered()
        XCTAssertTrue(hover.isShown, "entering the header's area, before any move in it")
    }

    func testAFlickPastTheTopEdgeShowsTheHeader() {
        let hover = makeHover()
        hover.exited(fromTop: -3)
        XCTAssertTrue(hover.isShown, "the last move skipped the edge and left the window through its top")
    }

    func testLeavingDownwardsHidesItAfterAMoment() async throws {
        let hover = makeHover()
        var changes: [Bool] = []
        hover.onChange = { changes.append($0) }
        hover.moved(fromTop: 0)
        hover.exited(fromTop: hover.headerHeight + 1)
        XCTAssertTrue(hover.isShown, "not at once, so it doesn't flicker")
        try await settle()
        XCTAssertFalse(hover.isShown)
        XCTAssertEqual(changes, [true, false])
    }

    func testComingBackInTimeKeepsIt() async throws {
        let hover = makeHover()
        hover.moved(fromTop: 0)
        hover.exited(fromTop: hover.headerHeight + 1)
        hover.entered()
        hover.moved(fromTop: 40)
        try await settle()
        XCTAssertTrue(hover.isShown)
    }

    func testAMenuFromTheToolbarKeepsItUntilItCloses() async throws {
        let hover = makeHover()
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
        let hover = makeHover()
        var pointer: CGFloat = 200
        hover.pointer = { pointer }
        hover.moved(fromTop: 0)
        hover.exited(fromTop: 200)
        pointer = 20
        try await settle()
        XCTAssertTrue(hover.isShown)
    }

    func testResetHidesItAtOnce() {
        let hover = makeHover()
        hover.moved(fromTop: 0)
        hover.reset()
        XCTAssertFalse(hover.isShown)
    }

    /// The area watched is one tracking area over the whole header, the window's width and as tall as its title bar
    /// and toolbar, over the sidebar and the note alike, whatever the views under it are.
    func testTheAreaWatchedIsTheWholeHeader() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbar = NSToolbar(identifier: "header")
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
        let toolbar = height - window.contentLayoutRect.maxY
        XCTAssertGreaterThan(toolbar, 40, "the title bar and the toolbar")
        XCTAssertEqual(rect.height, toolbar, "down to the header's bottom")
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
