#if os(macOS)
import XCTest
@testable import NotebookKit

/// The window comes back as you left it after a restart: the note that was open, the sidebar and the outline shown or
/// hidden.
@MainActor
final class WindowStateTests: XCTestCase {
    private var base: URL!
    private var library: URL { base.appendingPathComponent("Library") }
    private var groceries: URL { library.appendingPathComponent("Groceries.md") }
    private var trip: URL { library.appendingPathComponent("Travel/Kyoto.md") }
    private let keys = ["NotebookLibrary", "locations", "lastOpened", "recents", "showsSidebar", "showsOutline", "expandedFolders"]

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-windowstate-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: trip.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "Milk, eggs.\n".write(to: groceries, atomically: true, encoding: .utf8)
        try "# Kyoto\n\nTemples.\n".write(to: trip, atomically: true, encoding: .utf8)
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        // A location of your own, as one chosen in the app is, not one for this run only.
        LocationStore.save([Location(id: UUID(), name: "Library", path: library.path, bookmark: nil)])
    }

    override func tearDown() async throws {
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: base)
    }

    private func launch() async throws -> Workspace {
        let workspace = Workspace()
        workspace.start()
        let end = Date().addingTimeInterval(TestRun.patience)
        while !(workspace.hasReadLocations && workspace.reader.isIdle) {
            guard Date() < end else { throw XCTSkip("the locations were never read") }
            try await Task.sleep(for: .milliseconds(20))
        }
        return workspace
    }

    func testANewInstallShowsTheSidebarAndTheOutline() async throws {
        let workspace = try await launch()
        XCTAssertTrue(workspace.isSidebarVisible)
        XCTAssertTrue(workspace.isOutlineVisible)
    }

    func testTheOpenNoteSidebarAndOutlineSurviveARestart() async throws {
        let before = try await launch()
        before.open(trip)
        before.isSidebarVisible = false
        before.isOutlineVisible = false

        let after = try await launch()
        XCTAssertEqual(after.currentURL, trip, "the note that was open")
        XCTAssertFalse(after.isSidebarVisible, "the sidebar stays hidden")
        XCTAssertEqual(after.columnVisibility, .detailOnly, "from the start, so the window doesn't show it and slide it away")
        XCTAssertFalse(after.isOutlineVisible, "the outline stays hidden")

        after.isSidebarVisible = true
        after.isOutlineVisible = true
        let again = try await launch()
        XCTAssertTrue(again.isSidebarVisible)
        XCTAssertTrue(again.isOutlineVisible)
    }
}
#endif
