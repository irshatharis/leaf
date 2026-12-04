import XCTest

/// On an iPhone, not the Simulator, which lets an app into any folder: a folder chosen in iCloud Drive at the welcome
/// can be written in at once and is still open after Leaf quits. Leaf must be freshly installed (no folder chosen yet),
/// and the folder, named by TEST_RUNNER_LEAF_FOLDER (default irsh-world), must be at the top of iCloud Drive.
final class PhoneICloudFolderTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testChosenICloudFolderOpensTodayAndAfterRelaunch() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("the Simulator doesn't keep apps out of folders they weren't given")
        #else
        let folder = ProcessInfo.processInfo.environment["LEAF_FOLDER"] ?? "irsh-world"
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        tap("Choose a Folder")
        pick(folder)
        tap("Start Writing")
        assertNoProblem("after Start Writing")
        assertFolderListed("daily-notes")

        app.terminate()
        app.launch()
        assertNoProblem("after Leaf opened again")
        assertFolderListed("daily-notes")
        #endif
    }

    /// In the system's folder picker, which opens where it was left: the folder at the top of iCloud Drive, then Open.
    private func pick(_ folder: String) {
        let open = app.buttons["DOCPicker.actionButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), "no folder picker: \(app.debugDescription)")
        let inside = app.otherElements.matching(NSPredicate(format: "identifier ENDSWITH %@", "Title: \(folder)")).firstMatch
        if !inside.waitForExistence(timeout: 3) {
            let row = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(folder), ")).firstMatch
            if !row.waitForExistence(timeout: 3) {
                let iCloud = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "iCloud Drive")).firstMatch
                if !iCloud.waitForExistence(timeout: 3) { tap("Browse") }
                tap("iCloud Drive")
            }
            app.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(folder), ")).firstMatch.tap()
            XCTAssertTrue(inside.waitForExistence(timeout: 10), "not in \(folder): \(app.debugDescription)")
        }
        open.tap()
    }

    private func assertNoProblem(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts.firstMatch
        if alert.waitForExistence(timeout: 6) {
            XCTFail("\(when): \(alert.label) \(alert.staticTexts.allElementsBoundByIndex.map(\.label))", file: file, line: line)
        }
    }

    /// Back to the folder's list, which shows what is in it.
    private func assertFolderListed(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 5) { back.tap() }
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "\(name) isn't listed: \(app.debugDescription)", file: file, line: line)
    }

    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 15), "no \(label): \(app.debugDescription)", file: file, line: line)
        element.tap()
    }
}
