#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// Notes opened from the Finder, the Dock icon or the leaf command open in the main window, also those outside every
/// folder in the sidebar; folders open in the sidebar.
public final class NotebookAppDelegate: NSObject, NSApplicationDelegate {
    /// Before a click on a reminder's notification, which can be what started the app, reaches it.
    public func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            // `-NotebookAppearance dark` or `light` at launch, for screenshots and the video: AppKit takes
            // AppleInterfaceStyle only from the system, so an argument cannot make a light Mac's app dark.
            switch UserDefaults.standard.string(forKey: "NotebookAppearance") {
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            default: break
            }
            ReminderNotifications.activate()
            Workspace.shared.followMainWindow()
        }
    }

    /// Files from the Finder or the leaf command come to `openDocuments` from now on. SwiftUI's own handling of them
    /// takes the main window down and puts it up again, which flashes the window each time. The files Leaf is started
    /// with still go through it, as that is what opens the window (`launchFiles`).
    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openDocuments(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
    }

    @objc private func openDocuments(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        let request = Self.request(in: event)
        MainActor.assumeIsolated {
            if request.newWindows { Workspace.shared.openInNewWindows(request.files) } else { Workspace.shared.openFromOutside(request.files) }
        }
    }

    /// Set to true in an Open Documents event, by `leaf -n`, for its notes to open in windows of their own. A parameter
    /// of the event the leaf command already sends to the very Leaf it found running, or starts Leaf with
    /// (`NSWorkspace.OpenConfiguration.appleEvent`): it reaches that copy of Leaf, which a `leaf://` address, going to
    /// whichever app Launch Services picks for it, might not.
    public static let newWindowsKeyword = AEKeyword(0x4C4E_776E) // 'LNwn'

    /// The files an Open Documents event names, and whether they open in windows of their own.
    static func request(in event: NSAppleEventDescriptor) -> (files: [URL], newWindows: Bool) {
        let newWindows = event.paramDescriptor(forKeyword: newWindowsKeyword)?.booleanValue == true
        guard let list = event.paramDescriptor(forKeyword: keyDirectObject) else { return ([], newWindows) }
        let files = (0..<list.numberOfItems).compactMap { index in
            list.atIndex(index + 1)?.coerce(toDescriptorType: DescType(typeFileURL)).flatMap { URL(dataRepresentation: $0.data, relativeTo: nil) }
        }
        return (files, newWindows)
    }

    /// What Leaf was started to open: SwiftUI opens the window while it handles the Open Documents event that started
    /// the app, so that event is the one being handled as the window first appears.
    @MainActor static var launchRequest: (files: [URL], newWindows: Bool) {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEOpenDocuments) else { return ([], false) }
        return request(in: event)
    }

    /// Quitting waits for notes still being written, off the main thread, which keeps going meanwhile. So it does for
    /// changes to to-dos, such as Move to Note….
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let workspace = Workspace.shared
            workspace.saveAll(quitting: true)
            PDFDrawingSession.saveAll()
            guard NoteDocument.isWriting || workspace.isWritingTodos || PDFInk.isWriting else { return .terminateNow }
            // The to-dos and PDFs are waited for ten seconds at most: quitting never gets stuck.
            let reply = QuitReply()
            Task { @MainActor in
                await workspace.todosWritten()
                await PDFInk.written()
                reply.send()
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(10))
                reply.send()
            }
            return .terminateLater
        }
    }

    /// Notes are written as you switch to another app.
    public func applicationWillResignActive(_ notification: Notification) {
        MainActor.assumeIsolated { Workspace.shared.saveAll() }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Workspace.shared.saveAll(quitting: true) }
    }

    /// Closing the window leaves Notebook running, as Notes does: the Dock icon and Window › Notebook bring it back,
    /// and SwiftUI would otherwise quit an app whose one window is closed.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The files Leaf was started with, handed over after the window opened. The window took them as it first appeared
    /// (`Workspace.start`): here SwiftUI redraws the window in the middle of opening a note, which could leave it without
    /// the note.
    public func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { Workspace.shared.openHandedOverAtLaunch(urls) }
    }
}

/// Lets quitting go on once, when the to-dos are written or the wait for them is over, and the notes are written.
@MainActor
private final class QuitReply {
    private var isSent = false

    func send() {
        guard !isSent else { return }
        isSent = true
        NoteDocument.whenAllWritten { NSApp.reply(toApplicationShouldTerminate: true) }
    }
}

@MainActor
extension Workspace {
    /// Folders and notes from the Finder, the Dock icon or the leaf command, all in the main window, brought to the
    /// front. A note outside every location is kept on its own (`keep`), which lets it into the recent files. Nothing
    /// waits for the locations to be looked up: which folders there are is known at once, also as the app starts.
    public func openFromOutside(_ urls: [URL]) {
        start()
        let opening = takeFromOutside(urls)
        guard !opening.isEmpty else { return }
        // Each goes into Back and the recent files; the last one shows.
        inMainWindow { [weak self] in opening.forEach { self?.open($0) } }
        NSApp?.activate()
    }

    /// The files Leaf was started with, as AppKit hands them over: those it opened as it started stay as they are.
    func openHandedOverAtLaunch(_ urls: [URL]) {
        openFromOutside(urls.filter { !launchFiles.contains($0.standardizedFileURL) })
    }

    /// What of `urls` Leaf opens: the folders, in the sidebar, and the notes, kept on their own.
    func takeFromOutside(_ urls: [URL]) -> [URL] {
        var opening: [URL] = []
        for url in urls.map(\.standardizedFileURL) {
            if FileNode.isFolder(url) {
                if location(containing: url) == nil { addLocation(url) }
                isSidebarVisible = true
                opening.append(url)
            } else if FileKind(url: url, isDirectory: false) == .note {
                keep(url)
                opening.append(url)
            }
        }
        return opening
    }

    /// Notes in windows of their own (`leaf -n`), each its own window, brought to the front. A note outside every
    /// location is kept on its own, as in the main window.
    public func openInNewWindows(_ urls: [URL]) {
        start()
        for url in takeFromOutside(urls) where FileKind(url: url, isDirectory: false) == .note { noteWindows.open(url) }
        NSApp?.activate()
    }

    /// File › Open: any Markdown, AsciiDoc or plain text note, anywhere, or a folder such as iCloud Drive to show in
    /// the sidebar.
    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = NoteSyntax.noteExtensions.sorted().compactMap { UTType(filenameExtension: $0) } + [.plainText, .folder]
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        openFromOutside(panel.urls)
    }

    /// Follows which window you are working in: the File and Edit menus have no note while another one, such as
    /// Settings, is in front, and a sheet over a window, or a panel such as Spelling, leaves it as it is.
    func followMainWindow() {
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated { Workspace.shared.windowBecameMain(window) }
        }
    }

    func windowBecameMain(_ window: NSWindow) {
        var window = window
        while let below = window.sheetParent ?? window.parent { window = below }
        let isMain = isMainWindow(window)
        if isOtherWindowInFront == isMain { isOtherWindowInFront = !isMain }
        let noteWindow = window.windowController as? NoteWindowController
        if frontNoteWindow !== noteWindow { frontNoteWindow = noteWindow }
        // What was kept for Undo while the main window was closed, if it couldn't go there as it opened.
        if isMain { moveUndoToMainWindow() }
    }
}

#endif
