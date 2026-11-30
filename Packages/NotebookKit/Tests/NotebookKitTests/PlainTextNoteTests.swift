import AppKit
import XCTest
@testable import NotebookKit

/// A `.txt` note is plain text: Markdown's marks in it are characters like any other, shown, typed and kept as they are.
@MainActor
final class PlainTextNoteTests: XCTestCase {
    static let note = """
    # Not a heading
    Some **not bold** and _not italic_ text, a [[Budget]] and a [link](https://example.com), #notatag.
    - [ ] not a to-do
    - not a bullet
    > not a quote

    | a | b |
    | --- | --- |
    ```
    not code
    ```
    $$
    x^2
    """

    func testTextFilesAreNotesInPlainText() {
        for name in ["Plan.txt", "Plan.TXT", "Plan.text"] {
            XCTAssertEqual(FileKind(url: URL(fileURLWithPath: "/a/\(name)"), isDirectory: false), .note, name)
            XCTAssertEqual(NoteSyntax(url: URL(fileURLWithPath: "/a/\(name)")), .plain, name)
        }
        XCTAssertNotEqual(FileKind(url: URL(fileURLWithPath: "/a/main.swift"), isDirectory: false), .note, "code is no note")
        XCTAssertNotEqual(FileKind(url: URL(fileURLWithPath: "/a/config.json"), isDirectory: false), .note)
    }

    func testANewNoteIsMarkdownEvenAmongTextFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("txt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.txt", "b.txt", "c.text"] { try "x".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        XCTAssertEqual(FileOperations.syntaxForNewNote(in: folder), .markdown)
    }

    func testEveryLineIsTextWithoutMarks() {
        let document = MarkdownParser.parse(Self.note, syntax: .plain)
        XCTAssertEqual(document.syntax, .plain)
        XCTAssertTrue(document.blocks.isEmpty, "no code, table, quote or maths")
        for line in document.lines {
            XCTAssertTrue(line.kind == .paragraph || line.kind == .blank, "\(line.kind)")
            XCTAssertEqual(line.content, line.range, "nothing before the text is punctuation")
            XCTAssertTrue(line.spans.isEmpty, "no inline Markdown")
        }
    }

    func testNoHeadingsToDosTagsOrLinksAreReadFromIt() {
        XCTAssertTrue(SearchIndex.headings(in: Self.note, syntax: .plain).isEmpty)
        XCTAssertTrue(Todos.open(in: Self.note, syntax: .plain).isEmpty)
        XCTAssertTrue(NoteTags.all(in: MarkdownParser.parse(Self.note, syntax: .plain)).isEmpty)
        XCTAssertNil(NoteTags.renaming(NoteTag("notatag"), to: "other", in: Self.note, syntax: .plain))
        XCTAssertTrue(LinkUpdate.links(in: Self.note as NSString, syntax: .plain).isEmpty)
        XCTAssertTrue(LinkUpdate.linkedNames(in: Self.note.lowercased(), syntax: .plain).isEmpty)
        XCTAssertEqual(NotePoints.text(of: "- [ ] milk\n# Shop", syntax: .plain), "- [ ] milk\n# Shop", "as it is written")
    }

    func testSearchShowsTheLineAsItIs() throws {
        let query = try XCTUnwrap(SearchCorpus.Query("heading"))
        XCTAssertEqual(SearchCorpus.snippet(of: "# Not a **heading**", query, syntax: .plain).text, "# Not a **heading**")
        XCTAssertEqual(SearchCorpus.snippet(of: "# Not a **heading**", query, syntax: .markdown).text, "Not a heading")
    }

    func testMarksShowAsTextInTheBodyFont() {
        let h = EditorHarness(Self.note, syntax: .plain)
        let length = (h.text as NSString).length
        XCTAssertEqual(h.visibleText(in: NSRange(location: 0, length: length)), h.text.replacingOccurrences(of: "\n", with: ""), "every mark shows")
        for index in 0..<length {
            XCTAssertNil(h.editor.layoutManager.object(at: index), "nothing drawn in place of text at \(index)")
            let font = h.editor.storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont
            XCTAssertEqual(font, EditorStyle.body, "the body font at \(index)")
        }
    }

    func testTypingPutsInWhatIsTyped() {
        let h = EditorHarness("", syntax: .plain)
        h.type("# Title\n- one\n[] task\n[[Bud")
        h.type("**bold** `code` |\t")
        XCTAssertEqual(h.text, "# Title\n- one\n[] task\n[[Bud**bold** `code` |\t", "no list goes on, no brackets close, no task is made, Tab is a tab")
        h.command(#selector(NSResponder.insertNewline(_:)))
        h.type("- [ ] ")
        h.command(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(h.text.hasSuffix("\n- [ ] \n"), "Return on an empty item leaves it: \(h.text.debugDescription)")
        h.command(#selector(NSResponder.deleteBackward(_:)))
        h.command(#selector(NSResponder.deleteBackward(_:)))
        XCTAssertTrue(h.text.hasSuffix("\n- [ ]"), "Delete takes one character at a time: \(h.text.debugDescription)")
    }

    func testFormattingLeavesTheTextAlone() {
        let h = EditorHarness("buy milk", syntax: .plain)
        h.select(NSRange(location: 4, length: 4))
        h.textView.toggleBoldface(nil)
        h.textView.makeHeading(nil)
        h.textView.makeChecklist(nil)
        h.textView.toggleTodo(nil)
        h.textView.addLink(nil)
        XCTAssertFalse(h.editor.insertTable())
        XCTAssertEqual(h.text, "buy milk")
    }

    func testPasteTakesTextAsItIs() {
        let h = EditorHarness("see ", syntax: .plain)
        h.caret(4)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("plain-text-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString("https://example.com\r\n# next", forType: .string)
        XCTAssertTrue(h.editor.paste(from: pasteboard, at: nil))
        XCTAssertEqual(h.text, "see https://example.com\n# next")
        pasteboard.releaseGlobally()
    }
}
