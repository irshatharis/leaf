#if os(macOS)
import XCTest
@testable import NotebookKit

/// How Leaf starts and opens notes: the note it starts with is open before the window first draws, a note it is
/// started to open isn't replaced by another, and a note opened by any route but a click in the sidebar has the
/// keyboard, so you can type in it at once.
@MainActor
final class OpeningTests: XCTestCase {
    private var base: URL!
    private var library: URL { base.appendingPathComponent("Library") }
    private var draft: URL { library.appendingPathComponent("Papers/Draft.md") }
    private var other: URL { library.appendingPathComponent("Papers/Other.md") }
    private var readme: URL { base.appendingPathComponent("Repo/README.md") }
    private var today: URL { library.appendingPathComponent("daily-notes/\(MomentFormat("YYYY-MM-DD").string(from: Date())).md") }
    private var window: NSWindow?
    private let keys = ["NotebookLibrary", "NotebookLibraryName", "locations", "keptFiles", "lastOpened", "recents", "expandedFolders"]

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-opening-\(UUID().uuidString)").standardizedFileURL
        for folder in [draft, readme, today].map({ $0.deletingLastPathComponent() }) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "# Draft\n\nText.\n".write(to: draft, atomically: true, encoding: .utf8)
        try "# Other\n\nMore.\n".write(to: other, atomically: true, encoding: .utf8)
        try "# Repo\n\nOutside every location.\n".write(to: readme, atomically: true, encoding: .utf8)
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        NotebookSettings.shared.dailyNotes = nil
    }

    override func tearDown() async throws {
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        NotebookSettings.shared.dailyNotes = nil
        window?.close()
        try? FileManager.default.removeItem(at: base)
    }

    private func useLibraryForThisRun() {
        UserDefaults.standard.set(library.path, forKey: "NotebookLibrary")
        UserDefaults.standard.set("Library", forKey: "NotebookLibraryName")
    }

    private func openTodayAtLaunch() {
        NotebookSettings.shared.dailyNotes = DailyNotes(location: library.path, folder: "daily-notes", format: "YYYY-MM-DD", template: nil, opensOnStartup: true)
    }

    /// Waits for the changes to files asked for so far, such as making today's note, and what they open.
    private func changesDone(_ workspace: Workspace) async {
        await workspace.changeFiles { _ in }.value
    }

    // MARK: - Starting

    func testTodaysNoteIsOpenWhenStartingReturns() throws {
        useLibraryForThisRun()
        openTodayAtLaunch()
        try "- [ ] Water the plants\n".write(to: today, atomically: true, encoding: .utf8)
        let workspace = Workspace()
        workspace.start()
        XCTAssertEqual(workspace.currentURL, today, "open for the window's first frame, not after it showed No Note Open")
    }

    /// Made off the main thread, today's note comes a moment after the window first draws.
    func testTheWindowShowsNothingWhileTodaysNoteIsMadeAtLaunch() async throws {
        useLibraryForThisRun()
        openTodayAtLaunch()
        let workspace = Workspace()
        workspace.start()
        XCTAssertNil(workspace.currentURL)
        XCTAssertTrue(workspace.isOpeningFirstNote, "nothing in the window rather than No Note Open")
        await changesDone(workspace)
        XCTAssertEqual(workspace.currentURL, today)
        try await TestRun.wait { workspace.isOpeningFirstNote }
        XCTAssertFalse(workspace.isOpeningFirstNote)
    }

    func testTheNoteOfLastTimeOutsideTheLocationsIsOpenWhenStartingReturns() async throws {
        // A location of your own, as one chosen in the app is: the note of last time is opened again only for those.
        LocationStore.save([Location(id: UUID(), name: "Library", path: library.path, bookmark: nil)])
        let before = Workspace()
        before.start()
        before.openFromOutside([readme])
        XCTAssertEqual(before.currentURL, readme)

        let after = Workspace()
        after.start()
        XCTAssertEqual(after.currentURL, readme, "open for the window's first frame, not once its bookmark is resolved")
    }

    /// `leaf README.md` starting Leaf, with today's note to make: SwiftUI opens the window while it handles the Open
    /// Documents event that started the app, and the note is open for its first frame. AppKit hands the file over after
    /// that, which opens nothing again, and today's note, made meanwhile, doesn't take its place.
    func testANoteLeafIsStartedToOpenIsOpenWhenStartingReturns() async throws {
        useLibraryForThisRun()
        openTodayAtLaunch()
        let workspace = Workspace()
        try handlingOpenDocuments([readme]) {
            workspace.start()
            XCTAssertEqual(workspace.currentURL, self.readme, "open for the window's first frame")
        }
        let history = workspace.history
        workspace.openHandedOverAtLaunch([readme])
        XCTAssertEqual(workspace.history, history, "not opened twice")
        await changesDone(workspace)
        XCTAssertEqual(workspace.currentURL, readme, "still the note Leaf was started to open")
    }

    /// Runs `body` while an Open Documents event for `files` is the one being handled.
    private func handlingOpenDocuments(_ files: [URL], _ body: @escaping () -> Void) throws {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments), targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        let list = NSAppleEventDescriptor.list()
        for (index, file) in files.enumerated() { list.insert(NSAppleEventDescriptor(fileURL: file), at: index + 1) }
        event.setParam(list, forKeyword: keyDirectObject)
        let handler = OpenDocumentsHandler(body)
        let manager = NSAppleEventManager.shared()
        manager.setEventHandler(handler, andSelector: #selector(OpenDocumentsHandler.handle(_:withReplyEvent:)),
                                forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
        defer { manager.removeEventHandler(forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments)) }
        var reply = AppleEvent()
        let status = manager.dispatchRawAppleEvent(try XCTUnwrap(event.aeDesc), withRawReply: &reply, handlerRefCon: UnsafeMutableRawPointer(bitPattern: 1)!)
        XCTAssertEqual(status, OSErr(noErr))
        XCTAssertTrue(handler.ran)
    }

    // MARK: - The keyboard

    /// The sidebar and the note in one window, the library read. The note's text is in the window while a note is
    /// open, and out of it while To-dos is shown, as SwiftUI shows one or the other (`showWhatIsOpen`).
    private func makeWindow() async throws -> (Workspace, SidebarController, NSWindow) {
        useLibraryForThisRun()
        let workspace = Workspace()
        let sidebar = SidebarController(workspace: workspace)
        workspace.start()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        self.window = window
        sidebar.scrollView.frame = NSRect(x: 0, y: 0, width: 260, height: 600)
        window.contentView!.addSubview(sidebar.scrollView)
        workspace.editor.view.frame = NSRect(x: 260, y: 0, width: 640, height: 600)
        window.contentView!.addSubview(workspace.editor.view)
        try await TestRun.wait { !(workspace.hasReadLocations && workspace.reader.isIdle) }
        await withCheckedContinuation { done in workspace.readFolders(to: draft, including: true) { done.resume() } }
        return (workspace, sidebar, window)
    }

    private func showWhatIsOpen(_ workspace: Workspace, in window: NSWindow) {
        if workspace.showsTodos {
            workspace.editor.view.removeFromSuperview()
        } else if workspace.editor.view.window == nil {
            window.contentView!.addSubview(workspace.editor.view)
        }
    }

    /// From To-dos, where the note's text is out of the window, to a note by each route but the sidebar.
    func testANoteOpenedFromToDosHasTheKeyboard() async throws {
        try "- [ ] Water the plants\n".write(to: today, atomically: true, encoding: .utf8)
        NotebookSettings.shared.dailyNotes = DailyNotes(location: library.path, folder: "daily-notes", format: "YYYY-MM-DD", template: nil, opensOnStartup: false)
        let (workspace, _, window) = try await makeWindow()
        let routes: [(String, () async -> Void)] = [
            ("⌘P", { workspace.open(.file(self.other)) }),
            ("today's note", { _ = await workspace.openTodaysNote().value }),
            ("the leaf command", { workspace.openFromOutside([self.readme]) }),
            ("Back", { workspace.goBack() }),
        ]
        for (route, open) in routes {
            workspace.open(draft)
            showWhatIsOpen(workspace, in: window)
            workspace.showTodos()
            showWhatIsOpen(workspace, in: window)
            window.makeFirstResponder(nil)

            await open()
            showWhatIsOpen(workspace, in: window)
            XCTAssertFalse(workspace.showsTodos, route)
            XCTAssertTrue(window.firstResponder === workspace.editor.textView, "\(route): typing goes into \(workspace.currentURL?.lastPathComponent ?? "nothing")")
        }
    }

    func testANoteOpenedByTheLeafCommandTakesTheKeyboardFromTheSidebar() async throws {
        let (workspace, sidebar, window) = try await makeWindow()
        workspace.open(draft)
        window.makeFirstResponder(sidebar.outline)
        workspace.openFromOutside([other])
        XCTAssertEqual(workspace.currentURL, other)
        XCTAssertTrue(window.firstResponder === workspace.editor.textView)
        XCTAssertEqual(workspace.editor.selection, NSRange(location: 0, length: 0), "the caret at the start of the note")
    }

    /// As in Notes: the arrow keys go on to the next file.
    func testANoteChosenInTheSidebarLeavesItTheKeyboard() async throws {
        let (workspace, sidebar, window) = try await makeWindow()
        workspace.open(other)
        window.makeFirstResponder(sidebar.outline)
        let node = try XCTUnwrap(workspace.node(for: draft))
        let row = sidebar.outline.row(forItem: node)
        XCTAssertGreaterThanOrEqual(row, 0)
        sidebar.outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        try await TestRun.wait { workspace.currentURL != draft }
        XCTAssertEqual(workspace.currentURL, draft)
        XCTAssertTrue(window.firstResponder === sidebar.outline)
    }
}

/// Stands in for SwiftUI's handling of Open Documents as the app starts.
private final class OpenDocumentsHandler: NSObject {
    private let body: () -> Void
    private(set) var ran = false

    init(_ body: @escaping () -> Void) { self.body = body }

    @objc func handle(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        ran = true
        MainActor.assumeIsolated { body() }
    }
}
#endif
