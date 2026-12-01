#if os(macOS)
import AppKit
import SwiftUI

/// The app's window, its settings and its menus. The app target only has to show this scene.
public struct NotebookScene: Scene {
    @State private var workspace = Workspace.shared
    @State private var settings = NotebookSettings.shared

    public init() {
        ReminderNotifications.activate()
    }

    public var body: some Scene {
        Window("Leaf", id: "main") {
            RootView()
                .onAppear {
                    workspace.start()
                    #if DEBUG
                    DebugRemote.startIfRequested(workspace: workspace)
                    #endif
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 820)
        // Open at every launch, also when it was closed as Notebook quit, which it no longer does by itself.
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Leaf") { Acknowledgements.showAbout() }
                if CommandLineTool.bundled.isAvailable {
                    Button("Install Command Line Tool…") { CommandLineTool.install() }
                }
            }
            CommandGroup(replacing: .importExport) {
                Button { workspace.chooseAppleNotesExport() } label: { Label("Import from Apple Notes…", systemImage: "square.and.arrow.down.on.square") }
                    .disabled(workspace.locations.isEmpty)
                Menu {
                    Button { workspace.export(as: .pdf) } label: { Label("PDF…", systemImage: "doc.richtext") }
                        .keyboardShortcut("e", modifiers: [.command, .option])
                    Button { workspace.export(as: .png) } label: { Label("PNG Image…", systemImage: "photo") }
                } label: {
                    Label("Export As", systemImage: "square.and.arrow.up.on.square")
                }
                .disabled(!workspace.hasVisibleNote)
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                // The file itself, as ⌘C in the Finder: the one selected in the sidebar while it has the keyboard, else
                // the file open in the window in front, whatever it is.
                Button { if let file = workspace.fileToCopy { workspace.copyFile(file) } else { beep() } } label: {
                    Label("Copy File", systemImage: "doc.on.doc")
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(workspace.fileInFront == nil && !workspace.isMainWindowInFront)
                Button { workspace.attachFiles() } label: { Label("Attach File…", systemImage: "paperclip") }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!workspace.hasMarkupNoteInFront)
            }
            CommandGroup(replacing: .textEditing) {
                TextCommands(workspace: workspace, settings: settings)
            }
            CommandGroup(replacing: .printItem) {
                Button { workspace.printNote() } label: { Label("Print…", systemImage: "printer") }
                    .disabled(!workspace.hasVisibleNote)
            }
            CommandGroup(replacing: .newItem) {
                Button { workspace.inMainWindow { workspace.newNote() } } label: { Label("New Note", systemImage: "square.and.pencil") }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(workspace.locations.isEmpty)
                Button { workspace.inMainWindow { workspace.newFolder() } } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(workspace.locations.isEmpty)
                Button { workspace.chooseFiles() } label: { Label("Open…", systemImage: "arrow.up.forward.square") }
                    .keyboardShortcut("o", modifiers: .command)
                // The main window's note, as Notes' Open Note in Separate Window.
                Button { if let url = workspace.noteInMainWindow { workspace.noteWindows.open(url) } } label: {
                    Label("Open Note in New Window", systemImage: "macwindow.badge.plus")
                }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(workspace.noteInMainWindow == nil)
                // Shows another folder in the sidebar, next to Open… as in other apps that open folders.
                Button { workspace.chooseLocation() } label: { Label("Open Folder…", systemImage: "plus.rectangle.on.folder") }
                Menu {
                    ForEach(workspace.recentURLs.prefix(10), id: \.self) { url in
                        let kind = FileKind(url: url, isDirectory: false)
                        Button { workspace.inMainWindow { workspace.open(url) } } label: {
                            Label(kind == .note ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent, systemImage: kind.symbol)
                        }
                    }
                    Divider()
                    Button("Clear Menu") { workspace.clearRecents() }
                        .disabled(workspace.recentURLs.isEmpty)
                } label: {
                    Label("Open Recent", systemImage: "clock")
                }
                Divider()
                // The file of the main window, as in Notes.
                // Dimmed with Settings in front or the main window closed: no file to act on.
                let file = workspace.fileInFront
                MoveToMenu(workspace: workspace, url: file)
                    .disabled(file == nil)
                Button { if let file { workspace.duplicate(file) } } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    .keyboardShortcut("d", modifiers: .command)
                    .disabled(file == nil)
                Button { workspace.renameInFront() } label: { Label("Rename", systemImage: "pencil") }
                    .disabled(!workspace.hasNoteInFront)
                // Without ⌘⌫, which deletes to the start of the line as you type; the sidebar takes it.
                Button { if let file { workspace.trashAfterAsking(file) } } label: { Label("Move to Trash", systemImage: "trash") }
                    .disabled(file == nil)
                if workspace.revertNote != nil {
                    Menu {
                        Button("Last Opened") { workspace.revertToLastOpened() }
                            .disabled(!workspace.canRevertToLastOpened)
                        Divider()
                        Button("Browse All Versions…") { workspace.browseVersions() }
                    } label: {
                        Label("Revert To", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
            // The window's own sidebar item, bound to the same state as the toolbar button.
            CommandGroup(replacing: .sidebar) {
                Button {
                    workspace.inMainWindow { withAnimation(Theme.slide) { workspace.isSidebarVisible.toggle() } }
                } label: {
                    Label(workspace.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left")
                }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(workspace.locations.isEmpty)
                Button {
                    workspace.inMainWindow { withAnimation(Theme.slide) { workspace.isOutlineVisible.toggle() } }
                } label: {
                    Label(workspace.isOutlineVisible ? "Hide Outline" : "Show Outline", systemImage: "sidebar.right")
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(workspace.locations.isEmpty || workspace.showsTodos)
                Divider()
                SortByPicker(folder: workspace.folderInView)
                Toggle(isOn: $settings.foldersFirst) { Label("Keep Folders on Top", systemImage: "folder") }
                Toggle(isOn: $settings.showsOnlyNotes) { Label("Show Only Notes", systemImage: "doc.text") }
                Toggle(isOn: $settings.dimsOtherFiles) { Label("Dim Files That Aren’t Notes", systemImage: "sun.min") }
                // The Finder's shortcut for its hidden files.
                Button { workspace.toggleAllHiddenFolders() } label: {
                    Label(workspace.showsAllHiddenFolders ? "Hide Hidden Folders" : "Show Hidden Folders",
                          systemImage: workspace.showsAllHiddenFolders ? "eye.slash" : "eye")
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(!workspace.hasHiddenFolders)
                Divider()
                Button { settings.changeTextSize(by: 1) } label: { Label("Bigger", systemImage: "textformat.size.larger") }
                    .keyboardShortcut("+", modifiers: .command)
                Button { settings.changeTextSize(by: -1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                    .keyboardShortcut("-", modifiers: .command)
                Button { settings.typography.size = 17 } label: { Label("Actual Size", systemImage: "textformat.size") }
                    .keyboardShortcut("0", modifiers: .command)
            }
            CommandMenu("Go") {
                // ⌘F finds in the note, as in Notes, whose search of its list is ⌥⌘F too. Search is ⌘K's, as Search at
                // the top of the sidebar is.
                Button { workspace.inMainWindow { workspace.openSearch() } } label: { Label("Search…", systemImage: "magnifyingglass") }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Button { workspace.inMainWindow { workspace.togglePalette(.commands) } } label: { Label("Command Palette…", systemImage: "command") }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(workspace.locations.isEmpty)
                Button { workspace.inMainWindow { workspace.togglePalette(.files) } } label: { Label("Go to File…", systemImage: "doc.text.magnifyingglass") }
                    .keyboardShortcut("p", modifiers: .command)
                    .disabled(workspace.locations.isEmpty)
                if settings.showsTodos {
                    Button { workspace.inMainWindow { workspace.showTodos() } } label: { Label("To-dos", systemImage: "checklist") }
                        .keyboardShortcut("r", modifiers: [.command, .shift])
                        .disabled(workspace.locations.isEmpty)
                }
                Divider()
                Button { workspace.inMainWindow { workspace.openTodaysNote() } } label: { Label("Today’s Daily Note", systemImage: "calendar") }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(workspace.locations.isEmpty)
                Button { workspace.inMainWindow { workspace.openDailyNote(.previous) } } label: {
                    Label("Previous Daily Note", systemImage: "calendar.day.timeline.left")
                }
                .disabled(workspace.locations.isEmpty)
                Button { workspace.inMainWindow { workspace.openDailyNote(.next) } } label: {
                    Label("Next Daily Note", systemImage: "calendar.day.timeline.right")
                }
                .disabled(workspace.locations.isEmpty)
                Divider()
                Button { workspace.inMainWindow { workspace.goBack() } } label: { Label("Back", systemImage: "chevron.backward") }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!workspace.canGoBack)
                Button { workspace.inMainWindow { workspace.goForward() } } label: { Label("Forward", systemImage: "chevron.forward") }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!workspace.canGoForward)
            }
            CommandMenu("Format") {
                formatButton(.bold, #selector(MarkdownTextView.toggleBoldface(_:)), nil, [])
                formatButton(.italic, #selector(MarkdownTextView.toggleItalics(_:)), "i", .command)
                formatButton(.strikethrough, #selector(MarkdownTextView.toggleStrikethrough(_:)), "x", [.command, .shift])
                // In a PDF too: the text selected on its pages.
                Button { workspace.highlight() } label: { Label(FormatCommand.highlight.name, systemImage: FormatCommand.highlight.symbol) }
                    .keyboardShortcut("h", modifiers: [.command, .control])
                    .disabled(!workspace.canHighlight)
                formatButton(.code, #selector(MarkdownTextView.toggleInlineCode(_:)), "e", .command)
                formatButton(.link, #selector(MarkdownTextView.addLink(_:)), "l", [.command, .shift])
                Divider()
                formatButton(.title, #selector(MarkdownTextView.makeTitle(_:)), "t", [.command, .shift])
                formatButton(.heading, #selector(MarkdownTextView.makeHeading(_:)), "h", [.command, .shift])
                formatButton(.subheading, #selector(MarkdownTextView.makeSubheading(_:)), "j", [.command, .shift])
                formatButton(.body, #selector(MarkdownTextView.makeBody(_:)), nil, [])
                Divider()
                formatButton(.checklist, #selector(MarkdownTextView.makeChecklist(_:)), nil, [])
                // To the note's text, or in To-dos to the row selected (`TodosTableView`).
                Button { NSApp.sendAction(#selector(MarkdownTextView.toggleTodo(_:)), to: nil, from: nil) } label: {
                    Label(checklist.name, systemImage: checklist.symbol)
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!workspace.hasMarkupNoteInFront && !workspace.showsTodos)
                formatButton(.bulletedList, #selector(MarkdownTextView.makeBulletedList(_:)), "7", [.command, .shift])
                formatButton(.numberedList, #selector(MarkdownTextView.makeNumberedList(_:)), "9", [.command, .shift])
                formatButton(.quote, #selector(MarkdownTextView.makeQuote(_:)), "'", .command)
                // As in Notes: a table, and with the caret in one, its rows and columns.
                Menu {
                    formatButton(.table, #selector(MarkdownTextView.insertTable(_:)), "t", [.command, .option], name: "Insert Table")
                    Divider()
                    tableButton("Add Row Above", "arrow.up", #selector(MarkdownTextView.addTableRowAbove(_:)), .upArrow)
                    tableButton("Add Row Below", "arrow.down", #selector(MarkdownTextView.addTableRowBelow(_:)), .downArrow)
                    tableButton("Add Column Left", "arrow.left", #selector(MarkdownTextView.addTableColumnLeft(_:)), .leftArrow)
                    tableButton("Add Column Right", "arrow.right", #selector(MarkdownTextView.addTableColumnRight(_:)), .rightArrow)
                    Divider()
                    // Numbers' keys.
                    tableButton("Delete Row", "minus.rectangle", #selector(MarkdownTextView.deleteTableRow(_:)), .delete, [.command, .option])
                    tableButton("Delete Column", "minus.rectangle.portrait", #selector(MarkdownTextView.deleteTableColumn(_:)), .delete, [.command, .control])
                    tableButton("Delete Table", "trash", #selector(MarkdownTextView.deleteTable(_:)))
                } label: {
                    Label("Table", systemImage: "tablecells")
                }
                Divider()
                Button { workspace.toggleDrawing() } label: {
                    Label(workspace.isDrawingInFront ? "Stop Drawing" : "Drawing", systemImage: "pencil.tip.crop.circle")
                }
                // A PDF is drawn on too.
                .disabled(!workspace.isMainWindowInFront || (workspace.note == nil ? workspace.currentPDF == nil : !workspace.hasMarkupNoteInFront))
                Divider()
                formatButton(.indent, #selector(MarkdownTextView.indentLines(_:)), "]", [.command, .option], name: "Increase Indent")
                formatButton(.outdent, #selector(MarkdownTextView.outdentLines(_:)), "[", [.command, .option], name: "Decrease Indent")
            }
            // The main window, also once it was closed, as Window › Notes in Notes.
            CommandGroup(before: .windowList) {
                MainWindowItem()
                Divider()
            }
        }

        Settings {
            SettingsView(workspace: workspace)
        }
    }

    /// Format › Table's rows and columns, there while the caret is in a table typed in as a grid; ⌥⌘ and an arrow add
    /// rows and columns, as in Notes.
    @ViewBuilder
    private func tableButton(_ title: String, _ symbol: String, _ action: Selector, _ key: KeyEquivalent? = nil,
                             _ modifiers: EventModifiers = [.command, .option]) -> some View {
        let button = Button { workspace.sendToNote(action) } label: { Label(title, systemImage: symbol) }
            .disabled(workspace.activeEditor()?.editor.caretContext.isInTable != true)
        if let key { button.keyboardShortcut(key, modifiers: modifiers) } else { button }
    }

    /// What ⌘L does now: in To-dos it ticks the to-do selected, which is open.
    private var checklist: ChecklistAction {
        if workspace.hasNoteInFront { return workspace.activeEditor()?.editor.caretContext.checklist ?? .makeTodos }
        return workspace.showsTodos ? .markDone : .makeTodos
    }

    private func formatButton(_ command: FormatCommand, _ action: Selector, _ key: Character?, _ modifiers: EventModifiers, name: String? = nil) -> some View {
        Button { NSApp.sendAction(action, to: nil, from: nil) } label: { Label(name ?? command.name, systemImage: command.symbol) }
            .keyboardShortcut(key.map { KeyboardShortcut(KeyEquivalent($0), modifiers: modifiers) })
            .disabled(!workspace.hasMarkupNoteInFront)
    }
}

/// Edit › Find, Spelling and Grammar, Transformations and Speech, as every Mac text app has them. Find finds in the
/// note (Go › Search, ⌥⌘F, finds in every note); Substitutions are left out, as Markdown needs its quotes and
/// dashes.
private struct TextCommands: View {
    let workspace: Workspace
    @Bindable var settings: NotebookSettings

    var body: some View {
        let hasNote = workspace.hasNoteInFront
        Menu {
            Button("Find…") { workspace.find(.showFindInterface) }
                .keyboardShortcut("f", modifiers: .command)
            Button("Find and Replace…") { workspace.find(.showReplaceInterface) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Find Next") { workspace.find(.nextMatch) }
                .keyboardShortcut("g", modifiers: .command)
            Button("Find Previous") { workspace.find(.previousMatch) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            // Without ⌘E, which is Code.
            Button("Use Selection for Find") { workspace.find(.setSearchString) }
            Button("Jump to Selection") { workspace.jumpToSelection() }
                .keyboardShortcut("j", modifiers: .command)
        } label: {
            Label("Find", systemImage: "magnifyingglass")
        }
        .disabled(!hasNote)
        Menu {
            Button("Show Spelling and Grammar") { workspace.sendToNote(#selector(NSText.showGuessPanel(_:))) }
                .keyboardShortcut(":", modifiers: .command)
            Button("Check Document Now") { workspace.sendToNote(#selector(NSText.checkSpelling(_:))) }
                .keyboardShortcut(";", modifiers: .command)
            Divider()
            Toggle("Check Spelling While Typing", isOn: $settings.checksSpelling)
            Toggle("Check Grammar With Spelling", isOn: $settings.checksGrammar)
            Toggle("Correct Spelling Automatically", isOn: $settings.correctsSpelling)
        } label: {
            Label("Spelling and Grammar", systemImage: "textformat.abc.dottedunderline")
        }
        Menu {
            Button("Make Upper Case") { NSApp.sendAction(#selector(NSResponder.uppercaseWord(_:)), to: nil, from: nil) }
            Button("Make Lower Case") { NSApp.sendAction(#selector(NSResponder.lowercaseWord(_:)), to: nil, from: nil) }
            Button("Capitalize") { NSApp.sendAction(#selector(NSResponder.capitalizeWord(_:)), to: nil, from: nil) }
        } label: {
            Label("Transformations", systemImage: "textformat")
        }
        .disabled(!hasNote)
        Menu {
            Button("Start Speaking") { workspace.sendToNote(#selector(NSTextView.startSpeaking(_:))) }
            Button("Stop Speaking") { workspace.sendToNote(#selector(NSTextView.stopSpeaking(_:))) }
        } label: {
            Label("Speech", systemImage: "waveform")
        }
        .disabled(!hasNote)
    }
}

/// Window › Notebook: brings the main window to the front, and opens it again after it was closed.
private struct MainWindowItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Leaf") { openWindow(id: "main") }
    }
}

/// Settings, in the system's tabbed window: where notes live, how they are set, what the sidebar shows, the app icon.
struct SettingsView: View {
    let workspace: Workspace
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: "general") { GeneralSettings(workspace: workspace) }
            Tab("Text", systemImage: "textformat", value: "text") { TextSettings() }
            Tab("Sidebar", systemImage: "sidebar.left", value: "sidebar") { SidebarSettings() }
            Tab("Daily Notes", systemImage: "calendar", value: "daily") { DailyNotesSettings(workspace: workspace) }
        }
        .frame(width: 540, height: 460)
    }
}

struct GeneralSettings: View {
    let workspace: Workspace

    var body: some View {
        Form {
            Section {
                ForEach(workspace.locations) { location in
                    HStack {
                        Image(systemName: location.path.hasPrefix(Location.iCloudDrivePath) ? "icloud" : "folder")
                            .foregroundStyle(Color.theme(Theme.accent))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(location.name)
                            Text(location.path).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Remove") { workspace.removeLocation(location.id) }
                    }
                }
                // The welcome screen's places, for keeping notes somewhere else later: add the new place, then remove
                // the old one. Removing deletes nothing.
                Menu("Add Folder") {
                    Button { workspace.keepNotes(in: .iCloudDrive) } label: { Label("iCloud Drive", systemImage: "icloud") }
                        .disabled(!isNew(.iCloudDrive))
                    Button { workspace.keepNotes(in: .thisMac) } label: { Label("On This Mac", systemImage: "laptopcomputer") }
                        .disabled(!isNew(.thisMac))
                    Divider()
                    Button { workspace.keepNotes(in: .chosenFolder) } label: { Label("Choose a Folder…", systemImage: "folder") }
                }
                .fixedSize()
            } header: {
                Text("Where your notes live")
            } footer: {
                Text("Leaf shows the notes in these folders. Removing one from Leaf deletes nothing.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Section("Notes") {
                let folder = workspace.defaultFolder
                LabeledContent("Default folder") {
                    if folder != nil {
                        DefaultFolderPopUp(workspace: workspace, folder: folder)
                            .fixedSize()
                    } else {
                        Text("Open a folder first").foregroundStyle(.secondary)
                    }
                }
                Text("Notes made with ⌘N go next to the note you have open, or into the folder you selected in the sidebar. Without either, they go to \(folder.map(workspace.place(of:)) ?? "the default folder").")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Toggle("Delete notes left empty", isOn: Bindable(NotebookSettings.shared).deletesEmptyNotes)
                Text("A note you leave or quit with no text in it, or only spaces, goes to the Trash, unless it has a reminder.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Toggle("Ask before deleting notes", isOn: Bindable(NotebookSettings.shared).asksBeforeDeletingNotes)
                Text("Leaf asks before a note with something in it goes to the Trash. Empty notes go right away.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            HeaderSettings()
            Section("Search") {
                LabeledContent("Indexed") {
                    Text(workspace.index.isBuilding ? "Reading your files…" : "\(workspace.index.count) files")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// A place whose Leaf folder isn't in the sidebar yet, and is there to be made: iCloud Drive's only while it is on.
    private func isNew(_ place: NotesPlace) -> Bool {
        guard let folder = place.folder else { return false }
        return !workspace.locations.contains { $0.url == folder.standardizedFileURL }
    }
}

struct HeaderSettings: View {
    @Bindable private var settings = NotebookSettings.shared

    var body: some View {
        Section("Window") {
            Picker("Header", selection: $settings.headerMode) {
                ForEach(HeaderMode.allCases) { Text($0.name).tag($0) }
            }
            Text("Show on Hover keeps the page clean: the traffic lights and toolbar come in when the pointer is anywhere over their place at the top of the window.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}
#endif
