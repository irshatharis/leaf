import XCTest
@testable import NotebookKit

/// The first run: the welcome screen shows while Leaf has no location (RootView), so a Mac that kept its locations
/// never sees it again, and choosing a place makes Leaf's folder there with the welcome note, open.
@MainActor
final class OnboardingTests: XCTestCase {
    private var base: URL!
    private var drive: URL { base.appendingPathComponent("Mobile Documents/com~apple~CloudDocs", isDirectory: true) }
    private let keys = ["locations", "lastOpened", "NotebookICloudDrive", "NotebookLibrary", "expandedFolders", "collapsedSections"]

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-onboarding-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        keys.forEach(UserDefaults.standard.removeObject(forKey:))
        UserDefaults.standard.set(drive.path, forKey: "NotebookICloudDrive")
    }

    override func tearDown() async throws {
        keys.forEach(UserDefaults.standard.removeObject(forKey:))
        try? FileManager.default.removeItem(at: base)
    }

    private func started() -> Workspace {
        let workspace = Workspace()
        workspace.start()
        return workspace
    }

    /// Updated from a version without the welcome screen, with a library chosen long ago: the settings as that version
    /// kept them, written as it wrote them, not through today's code.
    func testAnInstalledLibraryNeverShowsTheWelcomeScreen() throws {
        let library = base.appendingPathComponent("irsh-world", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try "Hello\n".write(to: library.appendingPathComponent("Hello.md"), atomically: true, encoding: .utf8)
        let kept = #"[{"id":"0F5C6E0A-7A8B-4C1D-9E2F-3A4B5C6D7E8F","name":"irsh-world","path":"\#(library.path)"}]"#
        UserDefaults.standard.set(Data(kept.utf8), forKey: "locations")
        UserDefaults.standard.set(library.appendingPathComponent("Hello.md").path, forKey: "lastOpened")
        let workspace = started()
        XCTAssertFalse(workspace.locations.isEmpty, "the window shows the library, not the welcome screen")
        XCTAssertEqual(workspace.locations.map(\.url), [library])
        XCTAssertEqual(workspace.currentURL, library.appendingPathComponent("Hello.md"), "the note of last time opens")
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.appendingPathComponent(NotesPlace.welcomeNoteName).path))
    }

    func testAFreshInstallShowsTheWelcomeScreen() {
        XCTAssertTrue(started().locations.isEmpty)
    }

    func testICloudDriveMakesALeafFolderThereWithTheWelcomeNoteOpen() throws {
        let workspace = started()
        workspace.keepNotes(in: .iCloudDrive)
        let leaf = drive.appendingPathComponent("Leaf", isDirectory: true)
        let welcome = leaf.appendingPathComponent(NotesPlace.welcomeNoteName)
        XCTAssertEqual(workspace.locations.map(\.url), [leaf])
        XCTAssertEqual(try String(contentsOf: welcome, encoding: .utf8), NotesPlace.welcomeNote)
        XCTAssertEqual(workspace.currentURL, welcome)
        XCTAssertNotNil(LocationStore.load().first { $0.url == leaf }, "kept for the next launch")
        XCTAssertFalse(started().locations.isEmpty, "the next launch has its library")
    }

    func testICloudDriveOffIsNoChoice() {
        UserDefaults.standard.set(base.appendingPathComponent("Missing/com~apple~CloudDocs").path, forKey: "NotebookICloudDrive")
        XCTAssertFalse(NotesPlace.isICloudDriveOn)
        XCTAssertNil(NotesPlace.iCloudDrive.folder)
        let workspace = started()
        workspace.keepNotes(in: .iCloudDrive)
        XCTAssertTrue(workspace.locations.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("Missing").path), "nothing made")
    }

    func testThisMacIsALeafFolderInDocuments() {
        XCTAssertEqual(NotesPlace.thisMac.folder, URL.documentsDirectory.appendingPathComponent("Leaf", isDirectory: true).standardizedFileURL)
    }

    /// Your other Mac made the folder and wrote in it: nothing is added, and its welcome note opens.
    func testAFolderWithNotesGetsNothingNew() throws {
        let leaf = drive.appendingPathComponent("Leaf", isDirectory: true)
        try FileManager.default.createDirectory(at: leaf, withIntermediateDirectories: true)
        try "Edited on the other Mac\n".write(to: leaf.appendingPathComponent(NotesPlace.welcomeNoteName), atomically: true, encoding: .utf8)
        try "Groceries\n".write(to: leaf.appendingPathComponent("Groceries.md"), atomically: true, encoding: .utf8)
        let workspace = started()
        workspace.keepNotes(in: .iCloudDrive)
        XCTAssertEqual(try String(contentsOf: leaf.appendingPathComponent(NotesPlace.welcomeNoteName), encoding: .utf8), "Edited on the other Mac\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: leaf.path).filter { !$0.hasPrefix(".") }.sorted(),
                       ["Groceries.md", NotesPlace.welcomeNoteName])
        XCTAssertEqual(workspace.currentURL, leaf.appendingPathComponent(NotesPlace.welcomeNoteName))
    }

    /// Notes from your other Mac that iCloud hasn't brought down yet, only placeholders on disk, are notes.
    func testAFolderOfNotesStillInICloudGetsNoWelcomeNote() throws {
        let leaf = drive.appendingPathComponent("Leaf", isDirectory: true)
        try FileManager.default.createDirectory(at: leaf, withIntermediateDirectories: true)
        try Data().write(to: leaf.appendingPathComponent(".Groceries.md.icloud"))
        try Data().write(to: leaf.appendingPathComponent(".DS_Store"))
        XCTAssertNil(try NotesPlace.prepare(leaf))
        XCTAssertFalse(FileManager.default.fileExists(atPath: leaf.appendingPathComponent(NotesPlace.welcomeNoteName).path))
        let empty = drive.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data().write(to: empty.appendingPathComponent(".DS_Store"))
        XCTAssertEqual(try NotesPlace.prepare(empty), empty.appendingPathComponent(NotesPlace.welcomeNoteName), "the Finder's own file isn't a note")
    }

    /// A vault of your own: Leaf shows it as it is.
    func testAChosenVaultGetsNoWelcomeNote() throws {
        let vault = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: vault.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try "Idea\n".write(to: vault.appendingPathComponent("Idea.md"), atomically: true, encoding: .utf8)
        XCTAssertNil(try NotesPlace.prepare(vault))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: vault.path).sorted(), [".obsidian", "Idea.md"])
    }
}
