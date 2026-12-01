#if os(macOS)
import AppKit
import PDFKit
import SwiftUI

/// The window: the welcome screen until there is a location, then the sidebar, the open file and its outline.
public struct RootView: View {
    @State private var workspace = Workspace.shared
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some View {
        Group {
            if workspace.locations.isEmpty {
                WelcomeView(workspace: workspace)
            } else {
                MainView(workspace: workspace)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .copiedCapsule(workspace)
        .onAppear {
            // Opening a folder from a file window, or with this one closed, brings this window back.
            workspace.showWindow = { [openWindow] in openWindow(id: "main") }
            workspace.mainWindowOpened()
        }
        .onDisappear { workspace.isMainWindowOpen = false }
    }
}

/// A Mac window like the system's own: a sidebar of files, the note, and an inspector with the note's outline.
struct MainView: View {
    @Bindable var workspace: Workspace
    @Environment(\.openSettings) private var openSettings
    @State private var settings = NotebookSettings.shared

    var body: some View {
        NavigationSplitView(columnVisibility: $workspace.columnVisibility) {
            SidebarOutline(workspace: workspace)
                .underHeader(settings.headerMode)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 400)
        } detail: {
            DetailColumn(workspace: workspace, headerMode: settings.headerMode)
                .inspector(isPresented: $workspace.showsOutline) {
                    OutlinePanel(workspace: workspace)
                        .underHeader(settings.headerMode)
                        .inspectorColumnWidth(min: 200, ideal: 240, max: 360)
                }
                .toolbar { DocumentToolbar(workspace: workspace) }
                .toolbar(removing: .title)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .navigationTitle(workspace.currentTitle)
        .background(WindowChrome(mode: settings.headerMode, back: { workspace.goBack() }, forward: { workspace.goForward() },
                                 palette: { workspace.togglePalette(.commands) })
            .ignoresSafeArea())
        .overlay { PaletteHost(workspace: workspace, actions: paletteActions) }
        .alert(conflictTitle, isPresented: Binding(get: { workspace.note?.conflict != nil }, set: { _ in }), presenting: workspace.note?.conflict) { _ in
            Button("Keep Both") { workspace.resolveConflict(.keepBoth) }
            Button("Keep This Version") { workspace.resolveConflict(.keepThis) }
            Button("Use the Other Version") { workspace.resolveConflict(.takeOther) }
        } message: { conflict in
            Text("It changed on \(conflict.source) while you were editing it here. Keep both to have the other version as a copy next to it.")
        }
    }

    private var paletteActions: PaletteActions {
        PaletteActions(
            openSettings: { tab in
                if let tab { UserDefaults.standard.set(tab, forKey: "settingsTab") }
                openSettings()
            },
            newFolder: { workspace.newFolder() },
            addLocation: { workspace.chooseLocation() }
        )
    }

    private var conflictTitle: String {
        "“\(workspace.currentTitle)” was changed somewhere else."
    }
}

private extension View {
    /// With the header shown on hover, a sidebar starts at the top of the window and the header comes in over it, so
    /// nothing moves as it shows and hides.
    func underHeader(_ mode: HeaderMode) -> some View {
        padding(.top, mode == .onHover ? 10 : 0)
            .ignoresSafeArea(.container, edges: mode == .onHover ? .top : [])
    }
}

/// The window's title bar without a title. Its header, the traffic lights and toolbar, is always shown or comes in
/// while the pointer is over its place (`HeaderHover`). Keys as in Neovim: ⌃O and ⌃I go back and forward, ⌃N and ⌃P
/// act as the down and up arrows in every list; and as in VS Code, ⌃⇧P opens the command palette.
private struct WindowChrome: NSViewRepresentable {
    let mode: HeaderMode
    let back: () -> Void
    let forward: () -> Void
    let palette: () -> Void

    func makeNSView(context: Context) -> HeaderZoneView { HeaderZoneView() }

    func updateNSView(_ view: HeaderZoneView, context: Context) {
        view.back = back
        view.forward = forward
        view.palette = palette
        view.mode = mode
    }
}

/// Covers the window, under everything and never hit, to watch the header's place with one tracking area: the window's
/// width, from its top edge to the header's bottom. The header is the title bar's view, which holds the traffic lights
/// and the toolbar, so they fade together.
final class HeaderZoneView: NSView {
    let hover = HeaderHover()
    var back: () -> Void = {}
    var forward: () -> Void = {}
    /// ⌃⇧P: the command palette, opened or closed as ⌘K does.
    var palette: () -> Void = {}
    var mode = HeaderMode.always {
        didSet {
            guard mode != oldValue else { return }
            hover.reset()
            updateTrackingAreas()
            showHeader(mode == .always, animated: true)
        }
    }
    private var zone: NSTrackingArea?
    private var keys: Any?

    override init(frame: NSRect) {
        super.init(frame: frame)
        hover.onChange = { [weak self] shown in self?.showHeader(shown, animated: true) }
        hover.pointer = { [weak self] in
            guard let window = self?.window else { return nil }
            return self?.fromTop(window.mouseLocationOutsideOfEventStream)
        }
        hover.holdsOpen = { [weak self] in self?.window?.childWindows?.contains(where: \.isVisible) == true }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let keys { NSEvent.removeMonitor(keys) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
        showHeader(mode == .always, animated: false)
        // The title bar may not be there yet as the window first shows.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            showHeader(mode == .always || hover.isShown, animated: false)
            updateTrackingAreas()
        }
        if keys == nil { watchKeys() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let zone { removeTrackingArea(zone) }
        zone = nil
        guard mode == .onHover, let window, let content = window.contentView else { return }
        hover.headerHeight = content.bounds.height - window.contentLayoutRect.maxY
        let place = NSRect(x: 0, y: content.bounds.height - hover.headerHeight, width: content.bounds.width, height: hover.headerHeight)
        let area = NSTrackingArea(rect: convert(place, from: nil), options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        zone = area
    }

    override func mouseEntered(with event: NSEvent) { hover.entered() }
    override func mouseMoved(with event: NSEvent) { hover.moved(fromTop: fromTop(event.locationInWindow)) }
    override func mouseExited(with event: NSEvent) { hover.exited(fromTop: fromTop(event.locationInWindow)) }

    private func fromTop(_ point: NSPoint) -> CGFloat {
        (window?.contentView?.bounds.height ?? 0) - point.y
    }

    /// The title bar's view, which AppKit gives the traffic lights and the toolbar.
    var header: NSView? { window?.standardWindowButton(.closeButton)?.superview }

    private func showHeader(_ shown: Bool, animated: Bool) {
        guard let header else { return }
        if shown { header.isHidden = false }
        guard animated else {
            header.alphaValue = shown ? 1 : 0
            header.isHidden = !shown
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HeaderHover.fade
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            header.animator().alphaValue = shown ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Hidden, the toolbar's buttons can't be clicked where they no longer show.
                guard let self, self.mode == .onHover, !self.hover.isShown else { return }
                header.isHidden = true
            }
        }
    }

    /// The window's own keys, by the modifiers held and the letter, wherever the keyboard is in it: a list, a note, the
    /// palette's field. ⌃P and ⌃⇧P are told apart by Shift.
    private enum ChromeKey {
        case back, forward, down, up, palette

        init?(_ event: NSEvent) {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
            case (.control, "o"): self = .back
            case (.control, "i"): self = .forward
            case (.control, "n"): self = .down
            case (.control, "p"): self = .up
            case ([.control, .shift], "p"): self = .palette
            default: return nil
            }
        }
    }

    private func watchKeys() {
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window, event.window === window, let key = ChromeKey(event) else { return event }
            switch key {
            case .back: back(); return nil
            case .forward: forward(); return nil
            case .palette: palette(); return nil
            case .down: return Self.arrow(NSDownArrowFunctionKey, keyCode: 125, like: event)
            case .up: return Self.arrow(NSUpArrowFunctionKey, keyCode: 126, like: event)
            }
        }
    }

    private static func arrow(_ key: Int, keyCode: UInt16, like event: NSEvent) -> NSEvent? {
        let characters = String(Character(UnicodeScalar(UInt16(key))!))
        return NSEvent.keyEvent(with: .keyDown, location: event.locationInWindow, modifierFlags: [.numericPad, .function],
                                timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                characters: characters, charactersIgnoringModifiers: characters,
                                isARepeat: event.isARepeat, keyCode: keyCode)
    }
}

// MARK: - Toolbar

/// As in Notes: back, forward and a new note on the left; the note's tools in the middle; sharing, more and the outline
/// on the right. Search is at the top of the sidebar.
struct DocumentToolbar: ToolbarContent {
    let workspace: Workspace

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { workspace.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!workspace.canGoBack)
                .help("Back")
            Button { workspace.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(!workspace.canGoForward)
                .help("Forward")
        }
        // Plain, like the buttons around it, and there with the sidebar hidden too. In a circle of its own: the toolbar
        // draws neighbouring buttons in one capsule, and on this side a ToolbarSpacer doesn't part them, so the button
        // brings its own glass.
        ToolbarItem(placement: .navigation) {
            Button { workspace.newNote() } label: {
                // The symbol as large and as high as the toolbar draws its own, in its 36 pt circle: the glass adds
                // 10 pt around the label.
                Label("New Note", systemImage: "square.and.pencil")
                    .imageScale(.large)
                    .offset(y: -1.5)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .help("New note (⌘N)")
        }
        .sharedBackgroundVisibility(.hidden)
        // The note's name, once its title has scrolled up under the toolbar. At most so wide that a long name never
        // pushes More and the outline into the toolbar's overflow menu in a window of the usual size.
        ToolbarItem(placement: .navigation) {
            Text(workspace.currentTitle)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: 220, alignment: .leading)
                .padding(.leading, 6)
                .opacity(workspace.showsTodos ? (workspace.isTitleScrolledAway ? 1 : 0) : workspace.currentURL != nil && (workspace.isTitleScrolledAway || workspace.note == nil) ? 1 : 0)
                .animation(Theme.quick, value: workspace.isTitleScrolledAway)
                .accessibilityAddTraits(.isHeader)
        }
        .sharedBackgroundVisibility(.hidden)

        // The note's tools in the middle, over the note, as in Notes: Format, Checklist, Table, Attach and Drawing; a
        // PDF's pen there too; none for a plain text note, which has no Markdown for them. (Between two flexible spaces
        // instead, they would sit off the middle by the width of the title before it, which is there while it doesn't
        // show.)
        if workspace.currentURL != nil, let note = workspace.note, NoteSyntax(url: note.url) != .plain {
            ToolbarItemGroup(placement: .principal) {
                FormatMenu(workspace: workspace)
                    .disabled(!note.isLoaded)
                Button { workspace.editor.beginEditing(then: .checklist) } label: { Label("Checklist", systemImage: "checklist") }
                    .help("Checklist")
                    .disabled(!note.isLoaded)
                TableButton(editor: workspace.editor)
                    .disabled(!note.isLoaded)
                Button {
                    // As in Notes: at the end of a note you haven't put the caret in.
                    workspace.editor.placeCaretForToolbar()
                    workspace.attachFiles()
                } label: {
                    Label("Attach", systemImage: "paperclip")
                }
                .help("Attach file (⇧⌘A)")
                .disabled(!note.isLoaded)
                DrawingToggle(workspace: workspace)
                    .disabled(!note.isLoaded)
            }
        } else if workspace.currentPDF != nil {
            // As on the iPad: on, the pages are drawn on right there; off again, what was drawn is in the PDF.
            ToolbarItem(placement: .principal) {
                DrawingToggle(workspace: workspace)
            }
        }

        ToolbarSpacer(.flexible)
        if let url = workspace.currentURL {
            if workspace.note == nil {
                ToolbarItem {
                    Button("Open in \(workspace.appName(opening: url) ?? "App")") { workspace.openOnItsOwn(url) }
                }
                ToolbarSpacer(.fixed)
            }
            ToolbarItemGroup {
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    .help("Share")
                MoreMenu(workspace: workspace, url: url)
            }
        }
        if workspace.showsTodos {
            ToolbarItem {
                Button { workspace.newTodoRequest += 1 } label: { Label("New To-do", systemImage: "plus") }
                    .help("New to-do for today")
            }
        } else {
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button {
                    withAnimation(Theme.spring) { workspace.isOutlineVisible.toggle() }
                } label: {
                    Label(workspace.isOutlineVisible ? "Hide Outline" : "Show Outline", systemImage: "sidebar.right")
                }
                .help(workspace.isOutlineVisible ? "Hide outline (⇧⌘B)" : "Show outline (⇧⌘B)")
            }
        }
    }
}

/// The formatting commands, as in Notes' Aa button: the text styles each set as it is in the note, the rest with
/// their symbols and keys, in glass like every menu of the app. They go to the note, which keeps the caret.
struct FormatMenu: View {
    let workspace: Workspace

    var body: some View {
        AppMenuButton {
            SharedMenus.format(workspace.editor, styleSize: MenuMetrics.mac.fontSize)
        } label: {
            Label("Format", systemImage: "textformat")
        }
        // A button, not a menu, so it has no arrow and shares one capsule with the tools after it, as Notes' Aa does.
        .help("Format")
    }
}

struct MoreMenu: View {
    let workspace: Workspace
    let url: URL

    var body: some View {
        AppMenuButton {
            if workspace.note != nil {
                MenuEntry("Remind Me…", "bell") { workspace.askForReminder(url) }
                MenuEntry.divider
            }
            MenuEntry("Rename", "pencil", enabled: workspace.note?.isLoaded == true) { workspace.editor.focusTitle() }
            SharedMenus.moveTo(url, workspace: workspace)
            MenuEntry("Duplicate", "plus.square.on.square", keys: "⌘D") { workspace.duplicate(url) }
            MenuEntry.divider
            MenuEntry("Copy File", "doc.on.doc", keys: "⇧⌘C") { workspace.copyFile(url) }
            MenuEntry("Copy Link", "link") { workspace.copyLink(url) }
            MenuEntry("Show in Finder", "finder") { workspace.revealInFinder(url) }
            if let note = workspace.note {
                MenuEntry.divider
                MenuEntry.submenu("Export As", "square.and.arrow.up.on.square", enabled: note.isLoaded) {
                    MenuEntry("PDF…", "doc.richtext", keys: "⌥⌘E") { workspace.export(as: .pdf) }
                    MenuEntry("PNG Image…", "photo") { workspace.export(as: .png) }
                }
                MenuEntry("Print…", "printer", keys: nil, enabled: note.isLoaded) { workspace.printNote() }
            }
            MenuEntry.divider
            MenuEntry("Move to Trash", "trash", destructive: true) { workspace.trashAfterAsking(url) }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .help("More")
    }
}

// MARK: - The note

struct DetailColumn: View {
    let workspace: Workspace
    var headerMode = HeaderMode.always

    var body: some View {
        Group {
            if workspace.showsTodos {
                TodosView(workspace: workspace)
            } else if let url = workspace.currentURL {
                if workspace.note != nil {
                    // The wait for a note still in iCloud shows below the toolbar, as a PDF's does.
                    ZStack {
                        NoteEditorView(editor: workspace.editor, topInset: headerMode == .always ? NoteEditorView.underToolbar : 0)
                            .ignoresSafeArea(.container, edges: .top)
                        NoteWaitingView(note: workspace.note)
                    }
                } else {
                    // What Preview and QuickTime Player open, Notebook draws itself; everything else is Quick Look's.
                    switch FileKind(url: url, isDirectory: false) {
                    case .pdf:
                        PDFFileView(url: url, find: workspace.find(in: url), isDrawing: workspace.drawsOnPDF == url, workspace: workspace) { workspace.report($0, $1) }
                            .id(url)
                    case .image: PictureFileView(url: url).id(url)
                    case .video: VideoFileView(url: url).id(url)
                    default: QuickLookView(url: url).id(url)
                    }
                }
            } else if !workspace.isOpeningFirstNote {
                EmptyState()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.theme(Theme.panel).ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if workspace.isDrawingInFront {
                DrawingPalette(workspace: workspace)
                    .padding(.bottom, 18)
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.spring, value: workspace.isDrawingInFront)
        .overlay {
            SwipeAnchor(swiper: workspace.pages)
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
        }
    }
}

/// The note fills the column and scrolls under the toolbar. With the header always shown, its title starts below the
/// toolbar's buttons; shown on hover, the header comes in over it.
struct NoteEditorView: NSViewRepresentable {
    let editor: EditorController
    var topInset: CGFloat = 0

    /// With the title's own room above it, this clears the toolbar's buttons.
    static let underToolbar: CGFloat = 20

    func makeNSView(context: Context) -> NSView { editor.view }
    func updateNSView(_ view: NSView, context: Context) { editor.setTopInset(topInset) }
}

// MARK: - Outline

// MARK: - Welcome

/// The first run: what Leaf is, and the one question it asks, where your notes live. Done once that is a location.
struct WelcomeView: View {
    let workspace: Workspace
    @State private var iCloudOn = NotesPlace.isICloudDriveOn
    @State private var place: NotesPlace = NotesPlace.isICloudDriveOn ? .iCloudDrive : .thisMac

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .padding(.bottom, 14)
            Text("Welcome to Leaf")
                .font(.system(size: 28, weight: .bold))
                .padding(.bottom, 6)
            Text("Calm, fast notes for your Mac, kept as plain Markdown files you own.")
                .font(.system(size: 14))
                .foregroundStyle(Color.theme(Theme.textSecondary))
                .multilineTextAlignment(.center)
                .padding(.bottom, 40)
            Text("Where should your notes live?")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 10)
            VStack(spacing: 8) {
                option(.iCloudDrive, "icloud", "iCloud Drive", recommended: iCloudOn, enabled: iCloudOn,
                       iCloudOn ? "A Leaf folder in iCloud Drive. Your notes sync to your other Macs."
                                : "iCloud Drive is off on this Mac. To use it, turn it on in System Settings, under your name, then iCloud.")
                option(.thisMac, "laptopcomputer", "On This Mac", "A Leaf folder in Documents, on this Mac only.")
                option(.chosenFolder, "folder", "Choose a Folder…", "A folder of Markdown you already have, such as an Obsidian vault.")
            }
            // The arrow keys move the choice, as in a group of radio buttons; Return continues.
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.downArrow) { move(1) }
            HStack {
                Text("You can change this later in Settings.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.theme(Theme.textTertiary))
                Spacer()
                Button(place == .chosenFolder ? "Choose…" : "Continue") { workspace.keepNotes(in: place) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
        }
        .frame(width: 500)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.theme(Theme.panel).ignoresSafeArea())
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // Turned on in System Settings meanwhile: iCloud Drive is there to choose when you come back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let on = NotesPlace.isICloudDriveOn
            if on != iCloudOn, place != .chosenFolder { place = on ? .iCloudDrive : .thisMac }
            iCloudOn = on
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let places = NotesPlace.allCases.filter { $0 != .iCloudDrive || iCloudOn }
        guard let index = places.firstIndex(of: place) else { return .ignored }
        place = places[min(max(index + step, 0), places.count - 1)]
        return .handled
    }

    /// One of the places, chosen by clicking it, as the choices in Setup Assistant are.
    private func option(_ option: NotesPlace, _ symbol: String, _ title: String, recommended: Bool = false, enabled: Bool = true,
                        _ text: String) -> some View {
        let chosen = place == option
        return Button { place = option } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(chosen ? Color.theme(Theme.accent) : Color.theme(Theme.textSecondary))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 13, weight: .semibold))
                        if recommended {
                            Text("Recommended")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.theme(Theme.accent))
                        }
                    }
                    Text(text)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.theme(Theme.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(chosen ? Color.theme(Theme.accent) : Color.theme(Theme.faint))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 10).fill(chosen ? Color.theme(Theme.accent).opacity(0.1) : Color.theme(Theme.card)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? Color.theme(Theme.accent) : Color.theme(Theme.cardBorder), lineWidth: chosen ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.75)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
#endif
