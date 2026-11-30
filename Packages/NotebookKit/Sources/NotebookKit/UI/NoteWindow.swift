#if os(macOS)
import AppKit
import SwiftUI

/// Notes open in windows of their own beside the main window, as Notes' Open Note in Separate Window: just the note,
/// no sidebar. A note has one such window at most, and opening it again brings that one to the front. A note open
/// here and in the main window is one note (`NoteDocument.open`), so the two show one text.
@MainActor
final class NoteWindows {
    private(set) var controllers: [NoteWindowController] = []
    private unowned let workspace: Workspace

    init(workspace: Workspace) {
        self.workspace = workspace
    }

    /// Opens `url` in a window of its own, or brings the one it has to the front.
    @discardableResult
    func open(_ url: URL) -> NoteWindowController {
        let url = url.standardizedFileURL
        if let open = controllers.first(where: { NoteDocument.sameFile($0.note.url, url) }) {
            open.showWindow(nil)
            return open
        }
        let controller = NoteWindowController(url: url, workspace: workspace, after: controllers.last?.window)
        controllers.append(controller)
        controller.showWindow(nil)
        return controller
    }

    func closed(_ controller: NoteWindowController) {
        controllers.removeAll { $0 === controller }
    }

    func controllers(showing note: NoteDocument) -> [NoteWindowController] {
        controllers.filter { $0.note === note }
    }
}

@MainActor
final class NoteWindowController: NSWindowController, NSWindowDelegate {
    let note: NoteDocument
    let editor = EditorController()
    private unowned let workspace: Workspace
    private let chrome = HeaderZoneView()
    static let frameName = "NoteWindow"

    init(url: URL, workspace: Workspace, after previous: NSWindow?) {
        self.workspace = workspace
        note = NoteDocument.open(url)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // A window, as asked for, also where System Settings prefer tabs, as Notes' separate windows are.
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 420, height: 320)
        window.backgroundColor = Theme.panel
        super.init(window: window)
        shouldCascadeWindows = false
        window.delegate = self
        let content = window.contentView!
        chrome.palette = { [weak workspace] in workspace?.inMainWindow { workspace?.togglePalette(.commands) } }
        // Before it is in the window, which shows the header as the mode says: shown on hover, it doesn't show first.
        followHeaderMode()
        chrome.frame = content.bounds
        chrome.autoresizingMask = [.width, .height]
        content.addSubview(chrome)
        editor.view.frame = content.bounds
        editor.view.autoresizingMask = [.width, .height]
        content.addSubview(editor.view)
        let waiting = PassThroughHostingView(rootView: NoteWaitingView(note: note))
        waiting.sizingOptions = []
        waiting.frame = content.bounds
        waiting.autoresizingMask = [.width, .height]
        content.addSubview(waiting)
        if let previous {
            // Set off from the last one, so both show.
            window.setFrame(previous.frame.offsetBy(dx: 24, dy: -24), display: false)
        } else if !window.setFrameUsingName(Self.frameName) {
            window.center()
        }
        editor.delegate = workspace
        // A note the main window doesn't have open: what happens to its file is followed here.
        if !note.isOpenElsewhere { workspace.watch(note) }
        window.title = title
        window.representedURL = note.url
        load()
        watchConflicts()
    }

    required init?(coder: NSCoder) { fatalError() }

    var title: String { note.url.deletingPathExtension().lastPathComponent }

    /// The note in the editor, its text or only its title while the text is on its way, with the keyboard in it.
    func load() {
        editor.load(text: note.isLoaded ? note.text : nil, folder: note.url.deletingLastPathComponent(), title: title,
                    meta: "", syntax: NoteSyntax(url: note.url))
        note.show(in: editor)
        editor.makeTextFirstResponder()
    }

    /// The note was renamed or moved, here or elsewhere.
    func noteMoved() {
        window?.title = title
        window?.representedURL = note.url
        editor.setTitle(title)
        editor.folderMoved(to: note.url.deletingLastPathComponent())
    }

    func save(quitting: Bool) {
        editor.saveDrawingsNow(waiting: quitting)
        note.update(text: editor.text)
        note.keepCopyOfChanges()
        if quitting { note.close() } else { note.saveNow() }
    }

    func windowWillClose(_ notification: Notification) {
        window?.saveFrame(usingName: Self.frameName)
        if workspace.frontNoteWindow === self { workspace.frontNoteWindow = nil }
        VersionsWindow.close(over: window)
        editor.endDrawing()
        note.update(text: editor.text)
        note.hide(from: editor)
        note.close()
        workspace.noteWindows.closed(self)
    }

    /// Always Shown or Show on Hover in Settings, as in the main window.
    private func followHeaderMode() {
        chrome.mode = withObservationTracking {
            NotebookSettings.shared.headerMode
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.followHeaderMode() }
        }
    }

    // MARK: - Conflicts

    private func watchConflicts() {
        withObservationTracking {
            _ = note.conflict
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.showConflict()
                self?.watchConflicts()
            }
        }
    }

    /// The main window asks itself when it shows the note too.
    private func showConflict() {
        guard let conflict = note.conflict, workspace.note !== note, let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "“\(title)” was changed somewhere else."
        alert.informativeText = "It changed on \(conflict.source) while you were editing it here. Keep both to have the other version as a copy next to it."
        alert.addButton(withTitle: "Keep Both")
        alert.addButton(withTitle: "Keep This Version")
        alert.addButton(withTitle: "Use the Other Version")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, note.conflict != nil else { return }
            let resolution: NoteDocument.Resolution = switch response {
            case .alertSecondButtonReturn: .keepThis
            case .alertThirdButtonReturn: .takeOther
            default: .keepBoth
            }
            editor.reload(text: note.resolve(resolution))
        }
    }
}

/// SwiftUI over AppKit that clicks and scrolling go through.
final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif
