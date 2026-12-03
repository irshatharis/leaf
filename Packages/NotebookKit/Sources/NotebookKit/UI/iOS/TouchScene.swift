#if os(iOS)
import SwiftUI
import UIKit

/// The app's window on iPhone, and the shortcuts of a hardware keyboard. The app target only has to show this scene.
public struct NotebookScene: Scene {
    @State private var workspace = Workspace.shared

    public init() {
        // Before a tap on a reminder's notification, which can be what started the app, reaches it.
        ReminderNotifications.activate()
        // Before the first frame, which would otherwise show the welcome screen until the locations are read.
        Workspace.shared.start()
        LaunchProbe.startIfRequested(workspace: Workspace.shared)
    }

    public var body: some Scene {
        WindowGroup {
            TouchRootView(workspace: workspace)
                .onAppear {
                    #if DEBUG
                    DebugRemote.startIfRequested(workspace: workspace)
                    #endif
                }
                .onOpenURL { workspace.openFromOutside($0) }
        }
        .commands { TouchCommands(workspace: workspace) }
    }
}

/// The welcome until there is a location and you start writing; then the iPhone's screens.
struct TouchRootView: View {
    @Bindable var workspace: Workspace
    @Environment(\.scenePhase) private var scenePhase
    /// The welcome stays after a folder is added, to show the daily notes found in it, until Start Writing.
    @State private var welcomes: Bool

    init(workspace: Workspace) {
        self.workspace = workspace
        _welcomes = State(initialValue: workspace.hasNothingToShow)
    }

    var body: some View {
        Group {
            if welcomes || workspace.hasNothingToShow {
                Onboarding(workspace: workspace) { welcomes = false }
            } else {
                PhoneBrowser(workspace: workspace)
            }
        }
        .onChange(of: workspace.hasNothingToShow) { _, nothing in if nothing { welcomes = true } }
        .tint(Color.theme(Theme.accent))
        .copiedCapsule(workspace)
        .alert(conflictTitle, isPresented: Binding(get: { workspace.note?.conflict != nil }, set: { _ in }), presenting: workspace.note?.conflict) { _ in
            Button("Keep Both") { workspace.resolveConflict(.keepBoth) }
            Button("Keep This Version") { workspace.resolveConflict(.keepThis) }
            Button("Use the Other Version") { workspace.resolveConflict(.takeOther) }
        } message: { conflict in
            Text("It changed on \(conflict.source) while you were editing it here. Keep both to have the other version as a copy next to it.")
        }
        .onChange(of: scenePhase) { _, phase in
            // Out of sight, iOS may end Notebook once it is suspended, or you may swipe it away: a note that can't be
            // written keeps what was typed in Notebook's folder at once.
            NoteDocument.mayBeEnded = phase != .active
            switch phase {
            case .background:
                workspace.saveAll()
            case .inactive: workspace.saveAll()
            case .active:
                workspace.cameToFront()
                workspace.refresh()
                // Back in front: a note that couldn't be written is tried again, and a copy kept meanwhile goes once
                // it is.
                workspace.note?.saveNow()
            @unknown default: break
            }
        }
    }

    private var conflictTitle: String {
        "“\(workspace.currentTitle)” was changed somewhere else."
    }
}

/// A hardware keyboard's shortcuts, as on the Mac, so that what ⌘K shows next to a command works here too.
/// Bold and italic are the text view's own (⌘B, ⌘I).
struct TouchCommands: Commands {
    let workspace: Workspace

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button { workspace.newNote() } label: { Label("New Note", systemImage: "square.and.pencil") }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(workspace.locations.isEmpty)
            Button { workspace.newFolderRequest += 1 } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(workspace.locations.isEmpty)
            Divider()
            Button { FileOpener.choose(for: workspace) } label: { Label("Open File…", systemImage: "doc.badge.plus") }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(replacing: .printItem) {
            Button { NoteExporter.print(workspace.editor, title: workspace.currentTitle) } label: { Label("Print…", systemImage: "printer") }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(workspace.note?.isLoaded != true)
        }
        // The system's own reach only what has the focus; these reach the changes to files too (`Workspace+Undo`).
        CommandGroup(replacing: .undoRedo) {
            Button { workspace.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .keyboardShortcut("z", modifiers: .command)
            Button { workspace.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            Button { NotebookSettings.shared.changeTextSize(by: 1) } label: { Label("Bigger", systemImage: "textformat.size.larger") }
                .keyboardShortcut("+", modifiers: .command)
            Button { NotebookSettings.shared.changeTextSize(by: -1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                .keyboardShortcut("-", modifiers: .command)
            Button { NotebookSettings.shared.typography.size = Typography().size } label: { Label("Actual Size", systemImage: "textformat.size") }
                .keyboardShortcut("0", modifiers: .command)
        }
        // ⌘F finds in the note, as on the Mac and in Notes, and Search is ⌥⌘F. UIKit's own Find menu still reaches only
        // a note with the keyboard, and takes ⌥⌘F for its Find and Replace while you type. Never dimmed: the menu bar
        // doesn't hear of a note loading.
        CommandGroup(after: .pasteboard) {
            // The file that is open, whatever it is, as ⌘C copies a file in Files.
            Button { if let url = workspace.currentURL { workspace.copyFile(url) } } label: { Label("Copy File", systemImage: "doc.on.doc") }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(workspace.currentURL == nil || workspace.showsTodos)
            Button { workspace.editor.findInNote() } label: { Label("Find…", systemImage: "magnifyingglass") }
                .keyboardShortcut("f", modifiers: .command)
            Button { workspace.editor.findInNote(replacing: true) } label: { Label("Find and Replace…", systemImage: "arrow.left.arrow.right") }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
        CommandMenu("Go") {
            Button { workspace.searchRequest += 1 } label: { Label("Search", systemImage: "magnifyingglass") }
                .keyboardShortcut("f", modifiers: [.command, .option])
            Button { workspace.togglePalette() } label: { Label("Command Palette", systemImage: "command") }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(workspace.locations.isEmpty && workspace.keptFiles.isEmpty)
            if NotebookSettings.shared.showsTodos {
                Button { workspace.showTodos() } label: { Label("To-dos", systemImage: "checklist") }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(workspace.locations.isEmpty)
            }
            Button { workspace.goBack() } label: { Label("Back", systemImage: "chevron.backward") }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!workspace.canGoBack)
            Button { workspace.goForward() } label: { Label("Forward", systemImage: "chevron.forward") }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!workspace.canGoForward)
        }
        // In the system's Format menu, after its Bold and Italic, which the text view turns into Markdown. The keys
        // themselves reach the note through its text view (`FormatShortcut`).
        CommandGroup(after: .textFormatting) {
            ForEach(Array(FormatShortcut.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                ForEach(group, id: \.name) { shortcut in format(shortcut) }
            }
        }
    }

    private func format(_ shortcut: FormatShortcut) -> some View {
        Button { workspace.editor.perform(shortcut) } label: { Label(shortcut.name, systemImage: shortcut.symbol) }
            .keyboardShortcut(KeyEquivalent(shortcut.key), modifiers: shortcut.modifiers)
            .disabled(workspace.note == nil)
    }
}

/// Settings, as a sheet: where notes live, how they are set, and what the lists show.
struct TouchSettings: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var addsLocation = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(workspace.locations) { location in
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(location.name)
                                Text(location.place).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        } icon: {
                            Image(systemName: location.isICloudDrive ? "icloud" : "folder")
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { workspace.removeLocation(location.id) }
                                .tint(.red)
                        }
                    }
                    Button { addsLocation = true } label: { Label("Open Folder", systemImage: "plus") }
                } header: {
                    Text("Folders")
                } footer: {
                    Text("Leaf shows the folders you open here and works on their files in place. Removing one leaves its files where they are.")
                }
                Section {
                    NavigationLink { TextSettings().navigationTitle("Text") } label: { Label("Text", systemImage: "textformat") }
                    NavigationLink { SidebarSettings().navigationTitle("Files") } label: { Label("Files", systemImage: "folder") }
                    NavigationLink { DailyNotesSettings(workspace: workspace).navigationTitle("Daily Notes") } label: {
                        Label("Daily Notes", systemImage: "calendar")
                    }
                    if let folder = workspace.defaultFolder {
                        NavigationLink { DefaultFolderList(workspace: workspace) } label: {
                            LabeledContent("Default Folder", value: workspace.folderName(folder))
                        }
                    } else {
                        LabeledContent("Default Folder", value: "–")
                    }
                    Toggle("Delete Notes Left Empty", isOn: Bindable(NotebookSettings.shared).deletesEmptyNotes)
                    Toggle("Ask Before Deleting Notes", isOn: Bindable(NotebookSettings.shared).asksBeforeDeletingNotes)
                } header: {
                    Text("Notes")
                } footer: {
                    Text("New notes go into the folder you’re in; made anywhere else, they go to the default folder. A note you leave with no text in it, or only spaces, is deleted, unless it has a reminder. Leaf asks before deleting a note with something in it; empty notes go right away.")
                }
                TodosSetting()
                Section {
                    LabeledContent("Indexed") {
                        Text(workspace.index.isBuilding ? "Reading your files…" : "\(workspace.index.count) files")
                    }
                } header: {
                    Text("Search")
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .folderImporter(isPresented: $addsLocation, workspace: workspace)
        }
    }
}
#endif
