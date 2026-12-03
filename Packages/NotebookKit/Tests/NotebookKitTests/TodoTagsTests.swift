import XCTest
@testable import NotebookKit

/// To-dos by tag: grouped under their tags, given and taken tags in To-dos, and a tag renamed in every note.
@MainActor
final class TodoTagsTests: XCTestCase {
    private var base: URL!
    private var library: URL { base.appendingPathComponent("Library") }
    private var errands: URL { library.appendingPathComponent("Errands.md") }
    private var work: URL { library.appendingPathComponent("Work.md") }
    private var plain: URL { library.appendingPathComponent("Plain.md") }

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-tags-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try "- [ ] Buy milk #personal\n- [ ] Renew passport\n".write(to: errands, atomically: true, encoding: .utf8)
        try "# Work\n\n- [ ] Call Anna #sintj 📅 2099-01-02\nNotes on #Sintj/planning and #sintj.\n".write(to: work, atomically: true, encoding: .utf8)
        try "Nothing tagged here, # not a tag.\n".write(to: plain, atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: "NotebookLibrary")
        try? FileManager.default.removeItem(at: base)
    }

    private func makeWorkspace() async throws -> Workspace {
        UserDefaults.standard.set(library.path, forKey: "NotebookLibrary")
        let workspace = Workspace()
        workspace.start()
        try await until { !workspace.index.isBuilding && workspace.todos.isReady }
        return workspace
    }

    private func until(_ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(TestRun.patience)
        while !condition(), Date() < end {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), "timed out")
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    // MARK: - Groups

    func testUntaggedFirstThenEachTagInOrder() {
        func item(_ note: String, _ line: Int, _ source: String) -> TodoList.Item {
            TodoList.Item(url: URL(fileURLWithPath: "/n/\(note).md"), note: note, todo: Todos.open(in: source).first!.with(line: line))
        }
        let items = [
            item("B", 0, "- [ ] b one #Personal"),
            item("A", 3, "- [ ] a later #sintj"),
            item("A", 1, "- [ ] a first #personal #sintj"),
            item("C", 0, "- [ ] loose"),
            item("A", 0, "- [ ] also loose"),
            item("A", 2, "- [ ] numbered #item10"),
            item("A", 4, "- [ ] numbered #item9"),
        ]
        let sections = TodoGroups.sections(todos: items, notes: [], grouping: .tag)
        let shown = sections.map { section in
            "\(section.title): " + section.rows.map { row in if case .todo(let item) = row { item.todo.text } else { "" } }.joined(separator: ", ")
        }
        XCTAssertEqual(shown, [
            ": also loose, loose",
            "item9: numbered",
            "item10: numbered",
            "personal: a first, b one",
            "sintj: a first, a later",
        ], "by note, then line; a tag as first written in that order; tags as Finder sorts names")
        XCTAssertEqual(sections.first?.kind, .untagged)
        XCTAssertEqual(sections.map(\.kind), sections.map(\.kind).sorted())

        let byDate = TodoGroups.sections(todos: items, notes: [], grouping: .date)
        XCTAssertEqual(byDate.map(\.kind), [.someday], "by date, tags change nothing")
        XCTAssertEqual(byDate.first?.rows.count, items.count)
    }

    func testAToDosTagsAreReadWithTheNotesAndListed() async throws {
        let workspace = try await makeWorkspace()
        XCTAssertEqual(workspace.todos.items.first { $0.todo.text == "Buy milk" }?.todo.tags, [NoteTag("personal")])
        XCTAssertEqual(Set(workspace.knownTags.map(\.key)), ["personal", "sintj", "sintj/planning"])
        let suggested = workspace.tagSuggestions("sin")
        XCTAssertEqual(Set(suggested.map(\.title)), ["sintj", "Sintj/planning"])
        XCTAssertEqual(suggested.first { $0.title == "sintj" }?.detail, "1 to-do")
        XCTAssertTrue(workspace.tagSuggestions("personal").isEmpty, "written out already")
    }

    /// A `#tag` typed in a to-do's words is found before the caret, and a tag picked takes its place, with a space
    /// after it, the caret past the space.
    func testATagTypedInAToDosWordsIsPickedInPlace() async throws {
        let workspace = try await makeWorkspace()
        let item = try XCTUnwrap(workspace.todos.items.first { $0.todo.text == "Renew passport" })
        let editing = TodoEditing(workspace: workspace, item: item)
        editing.title = "Renew passport #si"
        XCTAssertEqual(editing.typedTag?.query, "si")
        let anchor = try XCTUnwrap(editing.typedTag?.anchor)
        editing.pickTag("sintj", at: anchor)
        XCTAssertEqual(editing.title, "Renew passport #sintj ")
        XCTAssertNil(editing.typedTag, "the caret is past the tag")
        editing.end()
    }

    // MARK: - Giving and taking

    func testTagsGivenTakenAndSwappedInTheNote() async throws {
        let workspace = try await makeWorkspace()
        func passport() throws -> TodoList.Item { try XCTUnwrap(workspace.todos.items.first { $0.todo.text == "Renew passport" }) }

        await workspace.setTodoTags(try passport().reference, adding: NoteTag("personal"), removing: [])?.value
        XCTAssertEqual(read(errands), "- [ ] Buy milk #personal\n- [ ] Renew passport #personal\n")
        try await until { (try? passport().todo.tags) == [NoteTag("personal")] }

        // Dragged from #personal to #sintj: the tag swaps in place.
        await workspace.setTodoTags(try passport().reference, adding: NoteTag("sintj"), removing: [NoteTag("personal")])?.value
        XCTAssertEqual(read(errands), "- [ ] Buy milk #personal\n- [ ] Renew passport #sintj\n")

        let manager = workspace.fileUndoManager
        XCTAssertEqual(manager.undoActionName, "Change Tags")
        manager.undo()
        try await until { self.read(self.errands) == "- [ ] Buy milk #personal\n- [ ] Renew passport #personal\n" }
        try await until { (try? passport().todo.tags) == [NoteTag("personal")] }

        // Off from its menu, and dropped among those without a tag.
        workspace.toggleTag(NoteTag("Personal"), on: try passport())
        await workspace.lastTodoWrite?.value
        XCTAssertEqual(read(errands), "- [ ] Buy milk #personal\n- [ ] Renew passport\n")
        XCTAssertEqual(manager.undoActionName, "Remove Tag")
    }

    // MARK: - Renaming

    func testATagRenamedInEveryNoteAndBackWithOneUndo() async throws {
        let workspace = try await makeWorkspace()
        // One note open in the editor: renamed there as an edit of its text.
        workspace.open(work)
        try await until { workspace.note?.isLoaded == true }
        try "- [ ] Email Bo #sintj\n- [ ] Plan #Personal\n".write(to: plain, atomically: true, encoding: .utf8)
        workspace.readAgain([library])
        try await until { workspace.todos.items.contains { $0.todo.text == "Email Bo" } }

        workspace.renameTag(NoteTag("sintj"), to: "Big Client")
        XCTAssertEqual(workspace.editor.text, "# Work\n\n- [ ] Call Anna #Big-Client 📅 2099-01-02\nNotes on #Big-Client/planning and #Big-Client.\n")
        await workspace.lastTodoWrite?.value
        XCTAssertEqual(read(plain), "- [ ] Email Bo #Big-Client\n- [ ] Plan #Personal\n")
        XCTAssertEqual(read(errands), "- [ ] Buy milk #personal\n- [ ] Renew passport\n", "a note without it stays as it was")
        try await until { workspace.knownTags.contains(NoteTag("big-client")) && !workspace.knownTags.contains(NoteTag("sintj")) }

        let manager = workspace.fileUndoManager
        XCTAssertEqual(manager.undoActionName, "Rename Tag")
        manager.undo()
        XCTAssertEqual(workspace.editor.text, "# Work\n\n- [ ] Call Anna #sintj 📅 2099-01-02\nNotes on #Sintj/planning and #sintj.\n", "as it was written")
        try await until { self.read(self.plain) == "- [ ] Email Bo #sintj\n- [ ] Plan #Personal\n" }
    }

    func testRenamingIntoATagThereIsUndoesOnlyWhatItRenamed() async throws {
        let workspace = try await makeWorkspace()
        workspace.renameTag(NoteTag("Personal"), to: "sintj")
        await workspace.lastTodoWrite?.value
        XCTAssertEqual(read(errands), "- [ ] Buy milk #sintj\n- [ ] Renew passport\n")
        workspace.fileUndoManager.undo()
        try await until { self.read(self.errands) == "- [ ] Buy milk #personal\n- [ ] Renew passport\n" }
        XCTAssertEqual(read(work), "# Work\n\n- [ ] Call Anna #sintj 📅 2099-01-02\nNotes on #Sintj/planning and #sintj.\n", "its own #sintj stay, and the tag goes back as it was written")
    }
}

private extension Todo {
    func with(line: Int) -> Todo {
        var todo = self
        todo.line = line
        return todo
    }
}
