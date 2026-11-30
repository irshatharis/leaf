#if os(macOS)
import XCTest
@testable import NotebookKit

/// Notes in windows of their own beside the main window (Open in New Window, ⌥⌘N, `leaf -n`): one window per note,
/// with the keyboard in it, a note open in both windows one text in both, and closing it leaving the app and the main
/// window as they are.
@MainActor
final class NoteWindowTests: XCTestCase {
    private var base: URL!
    private var library: URL { base.appendingPathComponent("Library") }
    private var draft: URL { library.appendingPathComponent("Papers/Draft.md") }
    private var other: URL { library.appendingPathComponent("Papers/Other.md") }
    private var readme: URL { base.appendingPathComponent("Repo/README.md") }
    private var main: NSWindow?
    private var workspace: Workspace?

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-notewindow-\(UUID().uuidString)").standardizedFileURL
        for folder in [draft, readme].map({ $0.deletingLastPathComponent() }) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "# Draft\n\nText.\n".write(to: draft, atomically: true, encoding: .utf8)
        try "# Other\n\nMore.\n".write(to: other, atomically: true, encoding: .utf8)
        try "# Repo\n\nOutside every location.\n".write(to: readme, atomically: true, encoding: .utf8)
        UserDefaults.standard.set(library.path, forKey: "NotebookLibrary")
        UserDefaults.standard.set("Library", forKey: "NotebookLibraryName")
    }

    override func tearDown() async throws {
        for controller in workspace?.noteWindows.controllers ?? [] { controller.close() }
        main?.close()
        for key in ["NotebookLibrary", "NotebookLibraryName"] { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: base)
    }

    /// The main window, with its sidebar and the note, as in the app, the library read, showing `note`.
    private func makeMainWindow(showing note: URL? = nil) async throws -> Workspace {
        let workspace = Workspace()
        self.workspace = workspace
        let sidebar = SidebarController(workspace: workspace)
        workspace.start()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("main-AppWindow-1")
        window.isReleasedWhenClosed = false
        main = window
        sidebar.scrollView.frame = NSRect(x: 0, y: 0, width: 260, height: 600)
        window.contentView!.addSubview(sidebar.scrollView)
        workspace.editor.view.frame = NSRect(x: 260, y: 0, width: 640, height: 600)
        window.contentView!.addSubview(workspace.editor.view)
        window.orderFront(nil)
        try await TestRun.wait { !(workspace.hasReadLocations && workspace.reader.isIdle) }
        if let note {
            workspace.open(note)
            try await TestRun.wait { workspace.note?.isLoaded != true }
        }
        return workspace
    }

    private func type(_ string: String, in editor: EditorController, at location: Int) {
        let textView = editor.textView
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.insertText(string, replacementRange: textView.selectedRange())
    }

    private func onDisk(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private var noteWindows: [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.windowController is NoteWindowController }
    }

    // MARK: - Opening

    func testANoteOpensInAWindowOfItsOwnWithTheKeyboardInItsText() async throws {
        let workspace = try await makeMainWindow(showing: other)
        let controller = workspace.noteWindows.open(draft)
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(noteWindows, [window], "one window more")
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.title, "Draft", "named after the note")
        XCTAssertEqual(controller.editor.text, "# Draft\n\nText.\n")
        XCTAssertTrue(window.firstResponder === controller.editor.textView, "you can type in it at once")
        XCTAssertEqual(controller.editor.textView.selectedRange(), NSRange(location: 0, length: 0))
        XCTAssertFalse(workspace.sidebar?.outline.window === window, "no sidebar")
        XCTAssertEqual(workspace.currentURL, other, "the main window keeps its note")
    }

    func testOpeningTheSameNoteAgainBringsItsWindowToTheFront() async throws {
        let workspace = try await makeMainWindow(showing: other)
        let first = workspace.noteWindows.open(draft)
        let second = workspace.noteWindows.open(other)
        XCTAssertEqual(noteWindows.count, 2, "a window for each note")
        let again = workspace.noteWindows.open(draft.deletingLastPathComponent().appendingPathComponent("./Draft.md"))
        XCTAssertTrue(again === first, "the window it has, not another")
        XCTAssertEqual(noteWindows.count, 2)
        XCTAssertTrue(NSApp.orderedWindows.first { $0.windowController is NoteWindowController } === first.window, "in front of the other")
        XCTAssertNil(first.window?.tabbedWindows, "windows, not tabs, also where System Settings prefer tabs")
        XCTAssertNotEqual(second.window?.frame, first.window?.frame, "the second is set off from the first, not over it")
    }

    func testClosingItLeavesTheMainWindowAndItsNote() async throws {
        let workspace = try await makeMainWindow(showing: draft)
        let controller = workspace.noteWindows.open(draft)
        controller.window?.performClose(nil)
        XCTAssertTrue(noteWindows.isEmpty)
        XCTAssertTrue(workspace.noteWindows.controllers.isEmpty)
        XCTAssertTrue(main?.isVisible == true)
        XCTAssertEqual(workspace.currentURL, draft)
        type("Still here. ", in: workspace.editor, at: 0)
        workspace.saveNote(showing: draft)
        try await TestRun.wait { !self.onDisk(self.draft).hasPrefix("Still here. ") }
        XCTAssertEqual(onDisk(draft), "Still here. # Draft\n\nText.\n", "the main window's note is still open and saved")
    }

    func testClosingTheWindowSavesWhatWasTypedInIt() async throws {
        let workspace = try await makeMainWindow(showing: other)
        let controller = workspace.noteWindows.open(draft)
        type("Typed. ", in: controller.editor, at: 0)
        controller.window?.performClose(nil)
        try await TestRun.wait { self.onDisk(self.draft) != "Typed. # Draft\n\nText.\n" }
        XCTAssertEqual(onDisk(draft), "Typed. # Draft\n\nText.\n")
    }

    // MARK: - One note in two windows

    func testWhatIsTypedInOneWindowShowsInTheOther() async throws {
        let workspace = try await makeMainWindow(showing: draft)
        let controller = workspace.noteWindows.open(draft)
        XCTAssertTrue(controller.note === workspace.note, "one note for both windows")
        type("Window ", in: controller.editor, at: 0)
        XCTAssertEqual(workspace.editor.text, "Window # Draft\n\nText.\n", "in the main window at once")
        let end = (workspace.editor.text as NSString).length
        type("Main.", in: workspace.editor, at: end)
        XCTAssertEqual(controller.editor.text, "Window # Draft\n\nText.\nMain.")
        workspace.saveAll()
        try await TestRun.wait { self.onDisk(self.draft) != "Window # Draft\n\nText.\nMain." }
        XCTAssertEqual(onDisk(draft), "Window # Draft\n\nText.\nMain.", "both edits written, once")
        XCTAssertNil(workspace.note?.conflict, "nothing to settle between the two windows")
    }

    func testTheCaretAndUndoOfEachWindowAreItsOwn() async throws {
        let workspace = try await makeMainWindow(showing: draft)
        let controller = workspace.noteWindows.open(draft)
        let noteUndo = try XCTUnwrap(controller.window?.undoManager)
        let mainUndo = try XCTUnwrap(main?.undoManager)
        XCTAssertFalse(noteUndo === mainUndo)
        let text = "# Draft\n\nText.\n" as NSString
        workspace.editor.textView.setSelectedRange(NSRange(location: text.range(of: "Text").location, length: 0))
        type("New ", in: controller.editor, at: 0)
        XCTAssertEqual(workspace.editor.textView.selectedRange().location, text.range(of: "Text").location + 4, "the caret stays at the word it was at")
        try await TestRun.wait { noteUndo.groupingLevel > 0 }
        XCTAssertTrue(noteUndo.canUndo)
        noteUndo.undo()
        XCTAssertEqual(controller.editor.text, text as String, "undone in the window it was typed in")
        XCTAssertEqual(workspace.editor.text, text as String, "and so in the other")
        XCTAssertFalse(mainUndo.canUndo, "the main window has nothing of it to undo")
    }

    func testTheWindowKeepsTheNoteWhenTheMainWindowOpensAnother() async throws {
        let workspace = try await makeMainWindow(showing: draft)
        let controller = workspace.noteWindows.open(draft)
        workspace.open(other)
        XCTAssertFalse(controller.note.isClosed, "still open in its own window")
        type("Later. ", in: controller.editor, at: 0)
        XCTAssertEqual(workspace.editor.text, "# Other\n\nMore.\n", "the main window's other note isn't touched")
        controller.window?.performClose(nil)
        try await TestRun.wait { self.onDisk(self.draft) != "Later. # Draft\n\nText.\n" }
        XCTAssertEqual(onDisk(draft), "Later. # Draft\n\nText.\n")
        XCTAssertTrue(controller.note.isClosed, "left once neither window has it")
    }

    func testANoteEmptiedAndLeftInTheMainWindowStaysWhileItsWindowHasIt() async throws {
        let workspace = try await makeMainWindow(showing: draft)
        let controller = workspace.noteWindows.open(draft)
        workspace.editor.textView.selectAll(nil)
        workspace.editor.textView.insertText("", replacementRange: workspace.editor.textView.selectedRange())
        XCTAssertEqual(controller.editor.text, "")
        workspace.open(other)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(FileManager.default.fileExists(atPath: draft.path), "not thrown away while it is open in its own window")
    }

    func testAChangeFromElsewhereShowsInBothWindows() async throws {
        let workspace = try await makeMainWindow(showing: draft)
        let controller = workspace.noteWindows.open(draft)
        await TestRun.watching()
        let coordinator = NSFileCoordinator()
        var error: NSError?
        coordinator.coordinate(writingItemAt: draft, options: [], error: &error) { url in
            try? "# Draft\n\nChanged on another device.\n".write(to: url, atomically: true, encoding: .utf8)
        }
        try await TestRun.wait { controller.editor.text != "# Draft\n\nChanged on another device.\n" }
        XCTAssertEqual(controller.editor.text, "# Draft\n\nChanged on another device.\n")
        XCTAssertEqual(workspace.editor.text, "# Draft\n\nChanged on another device.\n")
    }

    func testTheWindowClosesWhenItsNoteGoesToTheTrash() async throws {
        let workspace = try await makeMainWindow(showing: other)
        workspace.noteWindows.open(draft)
        _ = await workspace.trash(draft).value
        try await TestRun.wait { !self.noteWindows.isEmpty }
        XCTAssertTrue(noteWindows.isEmpty)
        XCTAssertTrue(main?.isVisible == true)
    }

    func testARenameFromTheWindowsTitleNamesTheWindow() async throws {
        let workspace = try await makeMainWindow(showing: other)
        let controller = workspace.noteWindows.open(draft)
        workspace.editor(controller.editor, commitTitle: "Plan")
        let renamed = draft.deletingLastPathComponent().appendingPathComponent("Plan.md")
        try await TestRun.wait { !FileManager.default.fileExists(atPath: renamed.path) || controller.window?.title != "Plan" }
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        XCTAssertEqual(controller.window?.title, "Plan")
        XCTAssertTrue(workspace.noteWindows.open(renamed) === controller, "the same note, under its new name")
    }

    // MARK: - The window you are working in

    func testTheMenusActOnTheNoteOfTheWindowInFront() async throws {
        let workspace = try await makeMainWindow(showing: other)
        let controller = workspace.noteWindows.open(draft)
        let window = try XCTUnwrap(controller.window)
        workspace.windowBecameMain(window)
        XCTAssertEqual(workspace.fileInFront, draft)
        XCTAssertTrue(workspace.hasNoteInFront)
        XCTAssertTrue(workspace.activeEditor()?.editor === controller.editor, "Find, Spelling, Print act on it")
        XCTAssertTrue(workspace.revertNote === controller.note)
        XCTAssertNil(workspace.noteInMainWindow, "Open Note in New Window is for the main window's note")
        workspace.windowBecameMain(try XCTUnwrap(main))
        XCTAssertEqual(workspace.fileInFront, other)
        XCTAssertTrue(workspace.activeEditor()?.editor === workspace.editor)
        XCTAssertEqual(workspace.noteInMainWindow, other)
        window.performClose(nil)
        XCTAssertNil(workspace.frontNoteWindow)
    }

    func testFormatGoesByTheNoteOfTheWindowInFrontPlainTextOrNot() async throws {
        let plain = library.appendingPathComponent("Papers/List.txt")
        try "milk\n# not a heading\n".write(to: plain, atomically: true, encoding: .utf8)
        let workspace = try await makeMainWindow(showing: plain)
        XCTAssertFalse(workspace.hasMarkupNoteInFront)
        let markdown = workspace.noteWindows.open(draft)
        workspace.windowBecameMain(try XCTUnwrap(markdown.window))
        XCTAssertTrue(workspace.hasMarkupNoteInFront, "a Markdown note in its own window, over a plain text one")
        workspace.windowBecameMain(try XCTUnwrap(main))
        workspace.open(other)
        try await TestRun.wait { workspace.note?.isLoaded != true }
        let text = workspace.noteWindows.open(plain)
        try await TestRun.wait { !text.note.isLoaded }
        workspace.windowBecameMain(try XCTUnwrap(text.window))
        XCTAssertTrue(workspace.hasNoteInFront)
        XCTAssertFalse(workspace.hasMarkupNoteInFront, "a plain text note in its own window, over a Markdown one")
        XCTAssertEqual(text.editor.syntax, .plain)
    }

    func testTheSidebarOffersToOpenANoteInANewWindow() async throws {
        let workspace = try await makeMainWindow(showing: other)
        let sidebar = try XCTUnwrap(workspace.sidebar)
        await withCheckedContinuation { done in workspace.readFolders(to: draft, including: true) { done.resume() } }
        let outline = sidebar.outline
        let row = try XCTUnwrap((0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? FileNode).map { FileNode.samePath($0.url, draft) } == true })
        let menu = NSMenu()
        sidebar.fill(menu, row: row)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "Open in New Window" })
        menu.performActionForItem(at: index)
        XCTAssertEqual(workspace.noteWindows.controllers.map(\.note.url), [draft])
    }

    // MARK: - From outside: leaf -n

    func testAnOpenDocumentsEventAsksForWindowsOfTheirOwnWithLeafsParameter() throws {
        let plain = openDocuments([draft], newWindows: false)
        XCTAssertEqual(NotebookAppDelegate.request(in: plain).files, [draft])
        XCTAssertFalse(NotebookAppDelegate.request(in: plain).newWindows, "leaf note.md: the main window")
        let flagged = openDocuments([draft, other], newWindows: true)
        XCTAssertEqual(NotebookAppDelegate.request(in: flagged).files, [draft, other])
        XCTAssertTrue(NotebookAppDelegate.request(in: flagged).newWindows)
    }

    func testLeafDashNOpensEachNoteInAWindowAndLeavesTheMainWindowsNote() async throws {
        let workspace = try await makeMainWindow(showing: other)
        workspace.openInNewWindows([draft, readme])
        XCTAssertEqual(workspace.noteWindows.controllers.map(\.note.url), [draft, readme])
        XCTAssertEqual(workspace.currentURL, other)
        XCTAssertTrue(workspace.isKept(readme), "a note outside every location is kept, as in the main window")
    }

    func testLeafWithoutDashNStillOpensInTheMainWindow() async throws {
        let workspace = try await makeMainWindow(showing: other)
        workspace.openFromOutside([draft])
        XCTAssertEqual(workspace.currentURL, draft)
        XCTAssertTrue(noteWindows.isEmpty)
    }

    /// `leaf -n` starting Leaf: the main window opens as it would by itself, and the notes in windows of their own
    /// once it is there.
    func testLeafDashNStartingLeafOpensTheNoteInItsOwnWindow() async throws {
        UserDefaults.standard.removeObject(forKey: "lastOpened")
        let workspace = Workspace()
        self.workspace = workspace
        try handling(openDocuments([readme], newWindows: true)) { workspace.start() }
        XCTAssertNil(workspace.currentURL, "not in the main window")
        try await TestRun.wait { workspace.noteWindows.controllers.isEmpty }
        XCTAssertEqual(workspace.noteWindows.controllers.map(\.note.url), [readme])
        let history = workspace.history
        workspace.openHandedOverAtLaunch([readme])
        XCTAssertEqual(workspace.history, history, "AppKit handing the file over afterwards opens nothing more")
        XCTAssertEqual(workspace.noteWindows.controllers.count, 1)
    }

    private func openDocuments(_ files: [URL], newWindows: Bool) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments), targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        let list = NSAppleEventDescriptor.list()
        for (index, file) in files.enumerated() { list.insert(NSAppleEventDescriptor(fileURL: file), at: index + 1) }
        event.setParam(list, forKeyword: keyDirectObject)
        if newWindows { event.setParam(NSAppleEventDescriptor(boolean: true), forKeyword: AEKeyword(0x4C4E_776E)) }
        return event
    }

    /// Runs `body` while `event` is the Apple event being handled, as SwiftUI opens the window while it handles the one
    /// that started the app.
    private func handling(_ event: NSAppleEventDescriptor, _ body: @escaping () -> Void) throws {
        let handler = EventHandler(body)
        let manager = NSAppleEventManager.shared()
        manager.setEventHandler(handler, andSelector: #selector(EventHandler.handle(_:withReplyEvent:)),
                                forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
        defer { manager.removeEventHandler(forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments)) }
        var reply = AppleEvent()
        let status = manager.dispatchRawAppleEvent(try XCTUnwrap(event.aeDesc), withRawReply: &reply, handlerRefCon: UnsafeMutableRawPointer(bitPattern: 1)!)
        XCTAssertEqual(status, OSErr(noErr))
        XCTAssertTrue(handler.ran)
    }
}

private final class EventHandler: NSObject {
    private let body: () -> Void
    private(set) var ran = false

    init(_ body: @escaping () -> Void) { self.body = body }

    @objc func handle(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        ran = true
        MainActor.assumeIsolated { body() }
    }
}
#endif
