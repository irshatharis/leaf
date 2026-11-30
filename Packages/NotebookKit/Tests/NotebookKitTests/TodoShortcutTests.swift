import AppKit
import XCTest
@testable import NotebookKit

/// ⌘L on to-dos ticks them or unticks them, as a click on their circles does; on other lines it makes them to-dos.
/// The Format menu says which it will do.
@MainActor
final class TodoShortcutTests: XCTestCase {
    private let commandL = #selector(MarkdownTextView.toggleTodo(_:))

    /// What a click on the circle of the to-do on the first line makes of `text`.
    private func clickingTheCircle(_ text: String) -> String {
        let h = EditorHarness(text)
        h.click(at: h.point(of: h.range(of: "[ ]").location))
        return h.text
    }

    func testCommandLTicksATodoAndUnticksItAsTheCircleDoes() {
        let text = "- [ ] Call mum\nNext"
        let h = EditorHarness(text)
        h.caret(h.range(of: "mum").location)
        h.command(commandL)
        XCTAssertEqual(h.text, clickingTheCircle(text), "ticked, not made plain text")
        XCTAssertEqual(h.editor.todo(onLine: 0)?.done, true)
        XCTAssertEqual(h.selection.location, h.range(of: "mum").location, "the caret stays in the words")
        h.settle(0.05)
        h.command(commandL)
        XCTAssertEqual(h.text, text, "unticked again")
    }

    func testCommandLOnARepeatingTodoWritesTheNextOneAsTheCircleDoes() {
        let line = "- [ ] Water the plants 🔁 every week 📅 2099-01-05"
        let h = EditorHarness(line + "\n- [ ] Call mum")
        h.caret(h.range(of: "plants").location)
        h.command(commandL)
        XCTAssertEqual(h.text, clickingTheCircle(line + "\n- [ ] Call mum"))
        XCTAssertTrue(h.text.hasPrefix("- [ ] Water the plants 🔁 every week 📅 2099-01-12\n- [x] Water"), "the next one above the done one")
        XCTAssertEqual(h.tickedRepeating, [0], "its next one is reminded of, as when the circle is clicked")
        h.settle(0.05)
        h.textView.undoManager?.undo()
        h.settle(0)
        XCTAssertEqual(h.text, line + "\n- [ ] Call mum", "one Undo takes back both")
    }

    func testCommandLMakesALineThatIsNotATodoOne() {
        let h = EditorHarness("Buy milk\nNext")
        h.caret(4)
        h.command(commandL)
        XCTAssertEqual(h.text, "- [ ] Buy milk\nNext")
    }

    func testCommandLOverTodosTicksThemAllAndThenUnticksThemAll() {
        let h = EditorHarness("- [x] Pack\n- [ ] Book the train\n\n- [ ] Call mum")
        h.select(NSRange(location: 0, length: (h.text as NSString).length))
        h.command(commandL)
        XCTAssertEqual((0..<4).map { h.editor.todo(onLine: $0)?.done }, [true, true, nil, true], "one open among them: all done")
        XCTAssertTrue(h.text.hasPrefix("- [x] Pack\n"), "the one done already stays as it was")
        h.settle(0.05)
        h.textView.undoManager?.undo()
        h.settle(0)
        XCTAssertEqual(h.text, "- [x] Pack\n- [ ] Book the train\n\n- [ ] Call mum", "one Undo takes back all of them")

        h.textView.undoManager?.redo()
        h.settle(0.05)
        h.select(NSRange(location: 0, length: (h.text as NSString).length))
        h.command(commandL)
        XCTAssertEqual((0..<4).map { h.editor.todo(onLine: $0)?.done }, [false, false, nil, false], "all done: all open again")
    }

    func testCommandLOverTodosAndOtherLinesMakesTheOthersTodosAndLeavesTheTodos() {
        let h = EditorHarness("- [x] Pack ✅ 2026-11-01\nBook the train\n- [ ] Call mum\n# Later")
        h.select(NSRange(location: 0, length: (h.text as NSString).length))
        h.command(commandL)
        XCTAssertEqual(h.text, "- [x] Pack ✅ 2026-11-01\n- [ ] Book the train\n- [ ] Call mum\n- [ ] Later", "the done one stays done")
    }

    func testTheMenuSaysWhatCommandLWillDo() {
        let h = EditorHarness("- [ ] Call mum\n- [x] Pack\nBuy milk")
        func title() -> String? {
            SharedMenus.format(h.editor, styleSize: 13).first { $0.keys == MenuKeys.text("L") }?.title
        }
        h.caret(h.range(of: "mum").location)
        XCTAssertEqual(title(), "Mark as Done")
        XCTAssertEqual(h.editor.caretContext.checklist, .markDone, "for the menu bar's Format menu")
        h.caret(h.range(of: "Pack").location)
        XCTAssertEqual(title(), "Mark as Not Done")
        XCTAssertEqual(h.editor.caretContext.checklist, .markNotDone)
        h.caret(h.range(of: "milk").location)
        XCTAssertNil(title(), "on a line that isn't a to-do the menu has Checklist alone")
        XCTAssertEqual(h.editor.caretContext.checklist, .makeTodos)
        h.select(NSRange(location: 0, length: (h.text as NSString).length))
        XCTAssertEqual(h.editor.caretContext.checklist, .makeTodos, "not all of them to-dos")
        h.select(NSRange(location: 0, length: h.range(of: "Pack").upperBound))
        XCTAssertEqual(h.editor.caretContext.checklist, .markDone, "one of them open")

        // Ticked with the circle, the menu follows.
        h.caret(h.range(of: "mum").location)
        h.editor.toggleCheckbox(line: 0)
        XCTAssertEqual(h.editor.caretContext.checklist, .markNotDone)
    }

    func testChecklistAddsAndRemovesTheBoxWhileCommandLTicks() {
        let h = EditorHarness("- [ ] Call mum\nNext")
        h.caret(h.range(of: "mum").location)
        h.command(#selector(MarkdownTextView.makeChecklist(_:)))
        XCTAssertEqual(h.text, "Call mum\nNext", "Checklist on a to-do takes the box away")
        h.command(#selector(MarkdownTextView.makeChecklist(_:)))
        XCTAssertEqual(h.text, "- [ ] Call mum\nNext", "and puts it back")
        h.editor.perform(.checklist)
        XCTAssertEqual(h.text, "Call mum\nNext", "the toolbar's Checklist does the same")
        XCTAssertNil(FormatCommand.checklist.keys, "⌘L is the tick's, not Checklist's")
    }
}
