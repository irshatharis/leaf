import XCTest
@testable import NotebookKit

/// Daily notes as Obsidian names and fills them: a Moment.js date format read back from file names, a template,
/// Obsidian's own settings taken over, and today's note made once, opened every time after.
@MainActor
final class DailyNotesTests: XCTestCase {
    private var library: URL!
    private var window: NSWindow?

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    private func write(_ format: String, _ date: Date) -> String {
        MomentFormat(format).string(from: date, calendar: Self.calendar)
    }

    private func daily(_ format: String = "", folder: String = "daily-notes", template: String? = nil) -> DailyNotes {
        DailyNotes(location: library.path, folder: folder, format: format, template: template, opensOnStartup: false)
    }

    override func setUp() async throws {
        library = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-daily-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        NotebookSettings.shared.dailyNotes = nil
    }

    override func tearDown() async throws {
        for key in ["NotebookLibrary", "NotebookLibraryName", "expandedFolders", "collapsedSections"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        NotebookSettings.shared.dailyNotes = nil
        window?.close()
        try? FileManager.default.removeItem(at: library)
    }

    // MARK: - The date format

    func testTokensWriteTheDateAsMomentDoes() {
        let date = day(2026, 11, 29, 14, 5, 9)
        XCTAssertEqual(write("YYYY-MM-DD", date), "2026-11-29")
        XCTAssertEqual(write("YY M D", day(2026, 3, 4)), "26 3 4")
        XCTAssertEqual(write("MM/DD", day(2026, 3, 4)), "03/04")
        XCTAssertEqual(write("dddd, MMMM Do YYYY", date), "Sunday, November 29th 2026")
        XCTAssertEqual(write("ddd D MMM", date), "Sun 29 Nov")
        XCTAssertEqual(write("HH:mm:ss", date), "14:05:09")
        // Foundation's "DD" would be the day of the year, 34.
        XCTAssertEqual(write("DD", day(2026, 2, 3)), "03")
    }

    func testBracketsAndOtherLettersStayAsTheyAre() {
        let date = day(2026, 11, 29)
        XCTAssertEqual(write("[Week of] YYYY", date), "Week of 2026")
        XCTAssertEqual(write("[YYYY-MM-DD] YYYY", date), "YYYY-MM-DD 2026")
        XCTAssertEqual(write("YYYY_x-Q", date), "2026_x-Q")
    }

    func testOrdinals() {
        let days = [1: "1st", 2: "2nd", 3: "3rd", 4: "4th", 11: "11th", 12: "12th", 13: "13th", 21: "21st", 22: "22nd", 23: "23rd", 31: "31st"]
        for (number, written) in days {
            XCTAssertEqual(write("Do", day(2026, 1, number)), written)
        }
    }

    func testSlashesInTheFormatMakeFolders() {
        let notes = daily("YYYY/MM/YYYY-MM-DD")
        XCTAssertEqual(notes.url(for: day(2026, 11, 29), calendar: Self.calendar).path, library.path + "/daily-notes/2026/11/2026-11-29.md")
        XCTAssertEqual(daily(folder: "").url(for: day(2026, 1, 2), calendar: Self.calendar).path, library.path + "/2026-01-02.md")
        XCTAssertEqual(daily(folder: "/Journal/Daily/").url(for: day(2026, 1, 2), calendar: Self.calendar).path, library.path + "/Journal/Daily/2026-01-02.md")
    }

    func testFileNamesAreReadBackAsTheirDay() {
        for format in ["", "YYYY/MM/YYYY-MM-DD", "dddd, MMMM Do YYYY", "[Day] D.M.YY", "YYYY-MM-DD HHmm"] {
            let notes = daily(format)
            let date = day(2026, 2, 7, format.contains("HH") ? 9 : 0, format.contains("mm") ? 30 : 0)
            XCTAssertEqual(notes.date(from: notes.url(for: date, calendar: Self.calendar), calendar: Self.calendar), date, format)
        }
    }

    func testOtherFilesAreNotDailyNotes() {
        let notes = daily()
        let folder = library.appendingPathComponent("daily-notes")
        XCTAssertNil(notes.date(from: folder.appendingPathComponent("Ideas.md"), calendar: Self.calendar))
        XCTAssertNil(notes.date(from: folder.appendingPathComponent("2026-02-30.md"), calendar: Self.calendar), "no such day")
        XCTAssertNil(notes.date(from: folder.appendingPathComponent("2026-11-29.pdf"), calendar: Self.calendar))
        XCTAssertNil(notes.date(from: library.appendingPathComponent("2026-11-29.md"), calendar: Self.calendar), "outside the folder")
        XCTAssertNil(daily("dddd YYYY-MM-DD").date(from: folder.appendingPathComponent("Monday 2026-11-29.md"), calendar: Self.calendar), "29 November 2026 is a Sunday")
    }

    // MARK: - Templates

    func testTemplatesAreFilledInAsInObsidian() {
        let notes = daily("YYYY/MM/YYYY-MM-DD")
        let date = day(2026, 11, 29, 8, 15)
        let text = notes.render("# {{title}}\n{{date}} at {{time}}\n{{date:dddd}} {{ DATE : MMM Do }} {{time:HH}}h\n{{other}}", date: date, calendar: Self.calendar)
        XCTAssertEqual(text, "# 2026-11-29\n2026/11/2026-11-29 at 08:15\nSunday Nov 29th 08h\n{{other}}")
    }

    func testTheCaretGoesUnderTheFirstHeading() {
        XCTAssertEqual(DailyNotes.caretLine(in: "## Today\n\n## Log\n\n## Notes\n"), 1)
        XCTAssertEqual(DailyNotes.caretLine(in: "Some words\nmore\n"), 2)
        XCTAssertEqual(DailyNotes.caretLine(in: "## Today\n- a\n"), 2)
        XCTAssertEqual(DailyNotes.caretLine(in: ""), 0)
    }

    // MARK: - Where they are set

    func testObsidiansSettingsAreTakenOver() throws {
        try FileManager.default.createDirectory(at: library.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try #"{"folder": "daily-notes", "template": "templates/daily-note"}"#.write(to: library.appendingPathComponent(".obsidian/daily-notes.json"), atomically: true, encoding: .utf8)
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-daily-other-\(UUID().uuidString)").standardizedFileURL
        let notes = try XCTUnwrap(DailyNotes.resolved(saved: nil, locations: [other, library]))
        XCTAssertEqual(notes.folderURL.path, library.path + "/daily-notes")
        XCTAssertEqual(notes.templateURL?.path, library.path + "/templates/daily-note.md")
        XCTAssertEqual(notes.url(for: day(2026, 11, 29), calendar: Self.calendar).lastPathComponent, "2026-11-29.md", "Obsidian's standard format")
        XCTAssertFalse(notes.opensOnStartup)

        let autorun = try XCTUnwrap(DailyNotes.obsidian(Data(#"{"folder": "/Journal/", "format": "YYYY/MMMM/D", "template": "T.md", "autorun": true}"#.utf8), in: library))
        XCTAssertEqual(autorun.folderURL.path, library.path + "/Journal")
        XCTAssertEqual(autorun.templateURL?.path, library.path + "/T.md")
        XCTAssertEqual(autorun.format, "YYYY/MMMM/D")
        XCTAssertTrue(autorun.opensOnStartup)
    }

    func testYourSettingsWinOverObsidiansWhileTheirLocationIsOpen() throws {
        try FileManager.default.createDirectory(at: library.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try #"{"folder": "daily-notes"}"#.write(to: library.appendingPathComponent(".obsidian/daily-notes.json"), atomically: true, encoding: .utf8)
        let yours = daily("DD.MM.YYYY", folder: "Journal")
        XCTAssertEqual(DailyNotes.resolved(saved: yours, locations: [library]), yours)
        let elsewhere = DailyNotes(location: "/nowhere", folder: "Journal", format: "", template: nil, opensOnStartup: false)
        XCTAssertEqual(DailyNotes.resolved(saved: elsewhere, locations: [library])?.folder, "daily-notes")
    }

    func testANewUserHasDailyNotesInTheFirstLocation() {
        let notes = DailyNotes.resolved(saved: nil, locations: [library])
        XCTAssertEqual(notes?.folderURL.path, library.path + "/Daily Notes")
        XCTAssertEqual(notes?.format, DailyNotes.standardFormat)
        XCTAssertNil(notes?.templateURL)
        XCTAssertEqual(notes?.opensOnStartup, false)
        XCTAssertNil(DailyNotes.resolved(saved: nil, locations: []))
    }

    // MARK: - Found in a folder

    private func files(_ paths: [String]) throws {
        for path in paths {
            let url = library.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
    }

    func testTheFolderOfDatedNotesIsFound() throws {
        try files(["2026-01-01.md", "notes/Plan.md", "notes/2026-02-01.md", "daily-notes/2026-11-30.md",
                   "daily-notes/.2026-12-01.md.icloud", "daily-notes/2026-12-02.md", "daily-notes/Ideas.md"])
        let found = DailyNotes.detected(in: library)
        XCTAssertEqual(found.folderURL.path, library.path + "/daily-notes")
        XCTAssertEqual(found.format, DailyNotes.standardFormat)
        XCTAssertNil(found.templateURL)
    }

    func testObsidiansSettingsWinOverDatedNotes() throws {
        try files(["daily-notes/2026-11-30.md", "daily-notes/2026-12-01.md"])
        try FileManager.default.createDirectory(at: library.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try #"{"folder": "Journal", "format": "YYYY/MM/DD"}"#.write(to: library.appendingPathComponent(".obsidian/daily-notes.json"), atomically: true, encoding: .utf8)
        let found = DailyNotes.detected(in: library)
        XCTAssertEqual(found.folder, "Journal")
        XCTAssertEqual(found.format, "YYYY/MM/DD")
    }

    func testNoDatedNotesNearTheTopGivesTheStandard() throws {
        try files(["notes/Plan.md", "notes/2026.md", "Archive/2025/2025-03-04.md", "lists/2026-13-01.md"])
        XCTAssertEqual(DailyNotes.detected(in: library), DailyNotes.resolved(saved: nil, locations: [library]))
    }

    // MARK: - Making today's note

    func testMakingTheNoteTwiceKeepsTheFirst() throws {
        for folder in ["templates", "daily-notes"] {
            try FileManager.default.createDirectory(at: library.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try "## Today\n\n## Log\n".write(to: library.appendingPathComponent("templates/daily-note.md"), atomically: true, encoding: .utf8)
        let notes = daily("YYYY/MM/YYYY-MM-DD", template: "templates/daily-note")
        let date = day(2026, 11, 29)
        let url = notes.url(for: date, calendar: Self.calendar)
        let first = Workspace.makeDailyNote(at: url, daily: notes, date: date)
        guard case .made(let text, let folder, let listing) = first else { return XCTFail("not made: \(first)") }
        XCTAssertEqual(text, "## Today\n\n## Log\n")
        XCTAssertEqual(folder.path, library.path + "/daily-notes", "the first folder there already")
        XCTAssertEqual(listing?.url.lastPathComponent, "2026", "the first folder made for it")
        try "## Today\n\nWritten.\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(Workspace.makeDailyNote(at: url, daily: notes, date: date), .existing)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "## Today\n\nWritten.\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), ["2026-11-29.md"])
    }

    func testANoteOnlyInICloudIsThere() throws {
        let folder = library.appendingPathComponent("daily-notes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent(".2026-11-29.md.icloud"))
        let notes = daily()
        let url = notes.url(for: day(2026, 11, 29), calendar: Self.calendar)
        XCTAssertEqual(Workspace.makeDailyNote(at: url, daily: notes, date: day(2026, 11, 29)), .existing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "no second note")
        XCTAssertEqual(notes.notes(calendar: Self.calendar).map(\.url.lastPathComponent), ["2026-11-29.md"], "found by its own name")
    }

    // MARK: - Previous and next

    func testPreviousAndNextSkipDaysWithoutANote() throws {
        let notes = daily("YYYY/MM/YYYY-MM-DD")
        for date in [day(2026, 10, 30), day(2026, 11, 2), day(2026, 11, 18), day(2026, 11, 29)] {
            let url = notes.url(for: date, calendar: Self.calendar)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "".write(to: url, atomically: true, encoding: .utf8)
        }
        try "".write(to: library.appendingPathComponent("daily-notes/2026/11/Plans.md"), atomically: true, encoding: .utf8)
        let found = notes.notes(calendar: Self.calendar)
        XCTAssertEqual(found.count, 4)
        func neighbor(_ date: Date, _ direction: DailyNotes.Direction) -> String? {
            DailyNotes.neighbor(of: date, direction, among: found, calendar: Self.calendar)?.deletingPathExtension().lastPathComponent
        }
        XCTAssertEqual(neighbor(day(2026, 11, 29), .previous), "2026-11-18")
        XCTAssertEqual(neighbor(day(2026, 11, 2), .previous), "2026-10-30", "across a month's folder")
        XCTAssertEqual(neighbor(day(2026, 11, 2), .next), "2026-11-18")
        XCTAssertEqual(neighbor(day(2026, 11, 20, 15), .previous), "2026-11-18", "from a day without one")
        XCTAssertEqual(neighbor(day(2026, 11, 20, 15), .next), "2026-11-29")
        XCTAssertNil(neighbor(day(2026, 10, 30), .previous))
        XCTAssertNil(neighbor(day(2026, 11, 29), .next))
    }

    // MARK: - In the window

    private func makeWorkspace() async throws -> Workspace {
        UserDefaults.standard.set(library.path, forKey: "NotebookLibrary")
        UserDefaults.standard.set("Vault", forKey: "NotebookLibraryName")
        let workspace = Workspace()
        workspace.start()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        self.window = window
        window.contentView = workspace.editor.view
        try await TestRun.wait { !(workspace.hasReadLocations && workspace.reader.isIdle) }
        return workspace
    }

    private func obsidianVault() throws {
        for folder in [".obsidian", "templates", "daily-notes"] {
            try FileManager.default.createDirectory(at: library.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try #"{"folder": "daily-notes", "template": "templates/daily-note"}"#.write(to: library.appendingPathComponent(".obsidian/daily-notes.json"), atomically: true, encoding: .utf8)
        try "## Today\n\n## Log\n\n## Notes\n".write(to: library.appendingPathComponent("templates/daily-note.md"), atomically: true, encoding: .utf8)
    }

    func testTodayOpensTheNoteMadeOnceFromTheTemplate() async throws {
        try obsidianVault()
        let workspace = try await makeWorkspace()
        let today = library.appendingPathComponent("daily-notes").appendingPathComponent(MomentFormat("YYYY-MM-DD").string(from: Date()) + ".md")
        let first = workspace.openTodaysNote()
        let second = workspace.openTodaysNote()
        let opened = await [first.value, second.value]
        XCTAssertEqual(opened, [today, today])
        XCTAssertEqual(try String(contentsOf: today, encoding: .utf8), "## Today\n\n## Log\n\n## Notes\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: today.deletingLastPathComponent().path), [today.lastPathComponent])
        XCTAssertEqual(workspace.currentURL, today)
        XCTAssertEqual(workspace.recentURLs(includingOpen: true).first, today)
        XCTAssertEqual(workspace.editor.selection, NSRange(location: ("## Today\n" as NSString).length, length: 0), "on the empty line under Today")
    }

    func testPreviousOpensTheDayBeforeTheOpenNote() async throws {
        try obsidianVault()
        for name in ["2026-11-02", "2026-11-18", "2026-11-29"] {
            try "".write(to: library.appendingPathComponent("daily-notes/\(name).md"), atomically: true, encoding: .utf8)
        }
        let workspace = try await makeWorkspace()
        workspace.open(library.appendingPathComponent("daily-notes/2026-11-18.md"))
        let previous = await workspace.openDailyNote(.previous).value
        XCTAssertEqual(previous?.lastPathComponent, "2026-11-02.md")
        XCTAssertEqual(workspace.currentURL?.lastPathComponent, "2026-11-02.md")
        let next = await workspace.openDailyNote(.next).value
        XCTAssertEqual(next?.lastPathComponent, "2026-11-18.md")
        // Today's note, left empty, was deleted on the way back: after the last day there is today again.
        workspace.open(library.appendingPathComponent("daily-notes/2026-11-29.md"))
        let today = await workspace.openDailyNote(.next).value
        XCTAssertEqual(today?.lastPathComponent, MomentFormat("YYYY-MM-DD").string(from: Date()) + ".md")
        XCTAssertEqual(workspace.currentURL, today)
    }
}
