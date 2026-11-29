import Foundation

/// Tags on to-dos: given and taken away in To-dos, offered as a tag is typed, and renamed in every note.
extension Workspace {
    /// Every tag in the notes, those in most notes first.
    var knownTags: [NoteTag] { todos.tags }

    /// The tags a tag being typed can become, best first: those that start with what was typed, then those with it
    /// somewhere, then loose matches. A tag written exactly so isn't offered.
    func tagSuggestions(_ query: String) -> [LinkSuggestion] {
        let folded = SearchIndex.fold(query)
        guard !folded.isEmpty else { return [] }
        let counts = todos.items.reduce(into: [NoteTag: Int]()) { counts, item in
            for tag in item.todo.tags { counts[tag, default: 0] += 1 }
        }
        let found = knownTags.enumerated().compactMap { offset, tag -> (tag: NoteTag, score: Int, offset: Int)? in
            guard tag.name != query, let score = SearchIndex.score(SearchIndex.fold(tag.name), folded), score >= FuzzyMatch.goodScore else { return nil }
            return (tag, score, offset)
        }
        return found.sorted { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }.prefix(8).map { found in
            let count = counts[found.tag] ?? 0
            return LinkSuggestion(kind: .tag, title: found.tag.name, detail: count == 0 ? "" : count == 1 ? "1 to-do" : "\(count) to-dos",
                                  insert: found.tag.name)
        }
    }

    public func editor(_ editor: EditorController, tagSuggestionsFor query: String) -> [LinkSuggestion] {
        tagSuggestions(query)
    }

    // MARK: - A to-do's tags

    /// Gives a to-do a tag, takes some away, or both: a tag given in place of one taken away goes where it was. Undo
    /// puts the line back as it was.
    @discardableResult
    func setTodoTags(_ todo: TodoReference, adding: NoteTag?, removing: [NoteTag], actionName: String = "Change Tags") -> Task<Void, Never>? {
        let todo = current(todo)
        return changeTodo(todo, actionName: actionName, edit: { text, line in
            NoteTags.change(in: text, line: line, adding: adding, removing: removing)
        }, undo: { [weak self] changed in
            self?.changeTodoLines(changed, from: [changed.source], to: [todo.source], actionName: actionName)
        })
    }

    /// The tag on a to-do, or off it when it has it: from its menu in To-dos.
    func toggleTag(_ tag: NoteTag, on item: TodoList.Item) {
        if item.todo.tags.contains(tag) {
            setTodoTags(item.reference, adding: nil, removing: [tag], actionName: "Remove Tag")
        } else {
            setTodoTags(item.reference, adding: tag, removing: [], actionName: "Add Tag")
        }
    }

    // MARK: - Renaming a tag

    /// Renames a tag in every note that has it, in to-dos and anywhere else, and the tags inside it with it. One step
    /// of Undo takes it back in every note, only where it renamed it.
    func renameTag(_ old: NoteTag, to typed: String) {
        guard let name = NoteTags.name(from: typed), name != old.name else { return }
        let manager = fileUndoManager
        let opens = manager.groupingLevel == 0
        if opens { manager.beginUndoGrouping() }
        renameTag(old, to: name, in: nil)
        if opens { manager.endUndoGrouping() }
    }

    /// `notes`: where to rename, and which of the tags there, for Undo; nil for every note with the tag.
    private func renameTag(_ old: NoteTag, to name: String, in notes: TagRenaming?) {
        let done = TagRenaming()
        let renamed = NoteTag(name)
        // The note in the editor, as an edit of its text. Where the editor keeps its own Undo apart (iPhone and iPad),
        // this Undo renames it back too.
        var shown: URL?
        if let note, note.isLoaded, notes.map({ $0.has(note.url) }) ?? true,
           let change = NoteTags.renaming(old, to: name, in: editor.text, syntax: editor.syntax, only: notes?.tags(in: note.url)) {
            shown = note.url
            if editor.changeLinks(change.changes, actionName: "Rename Tag") {
                saveNote(showing: note.url)
                if editor.textView.undoManager !== fileUndoManager { done.keep(change.renamed, in: note.url) }
            }
        }
        keepTodoChangeForUndo("Rename Tag") { [weak self] in self?.renameTag(renamed, to: old.name, in: done) }
        // After the writes asked for before: Undo pressed at once knows then where this one renamed it.
        chainTodoWrite { [weak self] in
            guard let self else { return }
            let folded = "#" + SearchIndex.fold(old.name)
            let candidates = notes?.urls ?? index.byPathSnapshot.values.filter { entry in
                entry.kind == .note && entry.locationID != SearchIndex.filesID && entry.folded?.contains(folded) == true
            }.map(\.url)
            let files = candidates.filter { url in shown.map { !FileNode.samePath($0, url) } ?? true }
            guard !files.isEmpty else { return }
            let written = await Task.detached(priority: .userInitiated) { () -> [URL] in
                files.filter { url in
                    var changed = false
                    FileOperations.rewrite(url) { text in
                        guard let change = NoteTags.renaming(old, to: name, in: text, syntax: NoteSyntax(url: url), only: notes?.tags(in: url)) else { return nil }
                        done.keep(change.renamed, in: url)
                        changed = true
                        return change.text
                    }
                    return changed
                }
            }.value
            guard !written.isEmpty else { return }
            index.refresh(folders: Array(Set(written.map { $0.deletingLastPathComponent() })), locations: locations)
        }
    }
}

/// Where a rename of a tag renamed it, by note, and which of the tags there, counted among those the new name holds,
/// and what each was: what Undo renames back. Known once the notes are written, off the main thread.
final class TagRenaming: @unchecked Sendable {
    private let lock = NSLock()
    private var notes: [String: (url: URL, tags: [Int: String])] = [:]

    func keep(_ tags: [Int: String], in url: URL) {
        lock.withLock { notes[Self.key(url)] = (url, tags) }
    }

    var urls: [URL] { lock.withLock { notes.values.map(\.url) } }
    func has(_ url: URL) -> Bool { lock.withLock { notes[Self.key(url)] != nil } }
    func tags(in url: URL) -> [Int: String] { lock.withLock { notes[Self.key(url)]?.tags ?? [:] } }

    private static func key(_ url: URL) -> String { HiddenFolders.withoutPrivate(url.standardizedFileURL.path) }
}
