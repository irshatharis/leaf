import Foundation

/// Where the welcome screen and Settings offer to keep your notes: a Leaf folder made for them in iCloud Drive or in
/// Documents, or a folder you already have. Once one is a location, Leaf has a library and the welcome screen is done.
public enum NotesPlace: Hashable, Sendable, CaseIterable {
    case iCloudDrive
    case thisMac
    case chosenFolder

    /// Leaf's own folder there. Nil for a folder you choose, and for iCloud Drive while it is off on this Mac.
    var folder: URL? {
        switch self {
        case .iCloudDrive:
            Self.isICloudDriveOn ? URL(fileURLWithPath: Location.iCloudDrivePath, isDirectory: true).appendingPathComponent("Leaf", isDirectory: true) : nil
        case .thisMac:
            URL.documentsDirectory.appendingPathComponent("Leaf", isDirectory: true).standardizedFileURL
        case .chosenFolder:
            nil
        }
    }

    /// iCloud Drive's folder is there and someone is signed in to iCloud. Without the app's own iCloud container the
    /// system says nothing more about iCloud Drive, and its folder can outlast turning it off.
    static var isICloudDriveOn: Bool {
        let drive = URL(fileURLWithPath: Location.iCloudDrivePath, isDirectory: true)
        #if DEBUG
        // A stand-in iCloud Drive (`-NotebookICloudDrive`) is on while its folder is there.
        if UserDefaults.standard.string(forKey: "NotebookICloudDrive") != nil { return Location.found(at: drive) == .folder }
        #endif
        return FileManager.default.ubiquityIdentityToken != nil && Location.found(at: drive) == .folder
    }

    static let welcomeNoteName = "Welcome to Leaf.md"

    /// Gets `folder` ready for notes: made if it isn't there, with the welcome note in it while it holds nothing else.
    /// A folder with files in it already (notes from your other Mac, or a vault you chose) gets nothing. Returns the
    /// welcome note when the folder has one, made now or on your other Mac.
    static func prepare(_ folder: URL) throws -> URL? {
        let files = FileManager.default
        let note = folder.appendingPathComponent(welcomeNoteName)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // A note iCloud hasn't brought down yet can be only ".Name.md.icloud" on disk, hidden, and is a note all the same.
        let names = try files.contentsOfDirectory(atPath: folder.path)
        if !names.contains(where: { !$0.hasPrefix(".") || $0.hasSuffix(".icloud") }) {
            try Data(welcomeNote.utf8).write(to: note, options: .withoutOverwriting)
        }
        return files.fileExists(atPath: note.path) ? note : nil
    }

    static let welcomeNote = """
        Every note is a Markdown file in this folder. Here is all you need to start.

        - **⌘N** starts a new note. **⇧⌘D** opens today’s daily note.
        - **⌘P** goes to any note, **⌥⌘F** searches inside them, and **⌘K** runs any command.
        - **⌘L** makes a line a to-do, and ticks it off. Tag it, as in #home, and **⇧⌘R** shows every to-do by tag.
        - **Leaf › Install Command Line Tool…** sets up `leaf`, and `leaf ideas.md` in Terminal opens a note here.

        - [ ] Tick this off with ⌘L #leaf

        Change where your notes live in Settings (⌘,).

        """
}
