#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import NotebookKit

/// To-dos as it shows in a window: its rows the height of what they show from the first frame, and a to-do opened to
/// edit growing in place, its fields inside its row and the rows after it moved down.
@MainActor
final class TodosTableTests: XCTestCase {
    private var base: URL!
    private var library: URL { base.appendingPathComponent("Library") }
    private var window: NSWindow?
    private let long = "Print the tickets for the whole family before Friday and put them in the blue folder"

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-todos-table-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try "- [ ] Call the bank\n- [ ] \(long)\n- [ ] Pack the adapter\n".write(to: library.appendingPathComponent("Trip.md"), atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        UserDefaults.standard.removeObject(forKey: "NotebookLibrary")
        try? FileManager.default.removeItem(at: base)
    }

    private func until(_ what: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(TestRun.patience)
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), "timed out waiting for \(what)")
    }

    private func showTodos() async throws -> (Workspace, TodosTableView) {
        UserDefaults.standard.set(library.path, forKey: "NotebookLibrary")
        let workspace = Workspace()
        workspace.start()
        try await until("the to-dos") { workspace.todos.isReady && workspace.todos.items.count == 3 }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TodosView(workspace: workspace))
        self.window = window
        window.orderFront(nil)
        window.layoutIfNeeded()
        let table = try XCTUnwrap(Self.find(TodosTableView.self, in: window.contentView))
        return (workspace, table)
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for subview in view.subviews { if let match = find(type, in: subview) { return match } }
        return nil
    }

    private static func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { all(type, in: $0) }
    }

    /// The rows were measured before the table had its width, as narrow as a column can be, and showed with gaps
    /// under the long ones until a moment later.
    func testALongTodoIsOneLineInAWideWindowFromTheFirstLayout() async throws {
        let (workspace, table) = try await showTodos()
        let rows = table.controllerRows
        let short = try XCTUnwrap(rows.firstIndex { $0.title == "Call the bank" })
        let longRow = try XCTUnwrap(rows.firstIndex { $0.title == long })
        XCTAssertEqual(table.rect(ofRow: longRow).height, table.rect(ofRow: short).height,
                       "the long to-do's words fit on one line in a column \(Int(TodosView.width)) wide, as the short one's do")
    }

    /// A to-do opened to edit grew its line for notes and its buttons inside a row as tall as it was before: they
    /// showed over its words, which went up out of the row.
    func testATodoBeingEditedGrowsItsRowToHoldItsFields() async throws {
        let (workspace, table) = try await showTodos()
        let rows = table.controllerRows
        let index = try XCTUnwrap(rows.firstIndex { $0.title == "Call the bank" })
        let before = table.rect(ofRow: index)
        let next = table.rect(ofRow: index + 1)
        let item = try XCTUnwrap(workspace.todos.items.first { $0.todo.text == "Call the bank" })

        NotificationCenter.default.post(name: DebugTodos.edit, object: nil, userInfo: ["item": item])
        // The line for notes and the buttons come in under the words.
        try await until("the row to grow") { table.rect(ofRow: index).height > before.height + 20 }
        try await Task.sleep(for: .milliseconds(600))
        window?.layoutIfNeeded()

        let grown = table.rect(ofRow: index)
        XCTAssertEqual(grown.minY, before.minY, "it grows in place")
        XCTAssertEqual(table.rect(ofRow: index + 1).minY, next.minY + grown.height - before.height, accuracy: 0.5, "the rows after it move down")
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: index, makeIfNecessary: false))
        let fields = Self.all(NSTextField.self, in: cell).filter { !$0.isHiddenOrHasHiddenAncestor }
        XCTAssertGreaterThanOrEqual(fields.count, 2, "the words and the line for notes")
        for field in fields {
            let frame = field.convert(field.bounds, to: table)
            XCTAssertTrue(grown.insetBy(dx: 0, dy: -0.5).contains(frame), "\(field.placeholderString ?? "a field") at \(frame) is inside its row \(grown)")
        }
        let title = try XCTUnwrap(fields.min { $0.convert($0.bounds, to: table).minY < $1.convert($1.bounds, to: table).minY })
        XCTAssertEqual(title.stringValue, "Call the bank")
        XCTAssertLessThan(title.convert(title.bounds, to: table).minY - grown.minY, 14, "the words stay at the top of the row")
    }

    /// ⌘L ticks the to-do selected, as a click on its circle does, and again before it goes unticks it.
    func testCommandLTicksTheTodoSelected() async throws {
        let (_, table) = try await showTodos()
        let file = library.appendingPathComponent("Trip.md")
        let rows = try XCTUnwrap(table.controller?.model.rows)
        let index = try XCTUnwrap(table.controllerRows.firstIndex { $0.title == "Call the bank" })
        // Selected as a click beside its words selects it.
        table.controller?.actions?.select(rows[index].id)
        table.window?.makeFirstResponder(table)
        let content = { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

        XCTAssertTrue(NSApp.sendAction(#selector(TodosTableView.toggleTodo(_:)), to: table, from: nil))
        try await until("the to-do to be done") { content().hasPrefix("- [x] Call the bank") }
        XCTAssertTrue(NSApp.sendAction(#selector(TodosTableView.toggleTodo(_:)), to: table, from: nil))
        try await until("the to-do to be open again") { content().hasPrefix("- [ ] Call the bank\n") }
    }
}

extension TodosTableView {
    /// The to-dos' words by row, as the table shows them.
    var controllerRows: [(title: String?, row: Int)] {
        (0..<numberOfRows).map { index in
            guard let rows = controller?.model.rows, rows.indices.contains(index), case .todo(let row, _, _) = rows[index] else { return (nil, index) }
            return (row.title, index)
        }
    }
}
#endif
