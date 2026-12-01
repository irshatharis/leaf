import Foundation

/// Every open to-do in the locations, for the To-dos list and their notifications. Read off the main thread from the
/// text search already keeps of every note, after it changed; a note that didn't change since isn't read again.
/// Folders you hide leave their to-dos out, as they leave search. After them, the to-dos in no note (`LooseTodos`).
@MainActor
@Observable
final class TodoList {
    /// An open to-do and the note it is in.
    struct Item: Identifiable, Hashable, Sendable {
        var url: URL
        /// The note's name, without ".md".
        var note: String
        /// When the note was last changed, to put the to-dos of the notes you work on first.
        var modified: Date?
        var todo: Todo
        /// In no note: added in To-dos (`LooseTodos`).
        var isLoose = false

        var id: String { url.path + "\u{0}\(todo.line)\u{0}" + todo.source }
        /// In no note and without words or lines under it: just added, or left so.
        var isNewAndEmpty: Bool { isLoose && todo.text.isEmpty && todo.lines.isEmpty }
        var reference: TodoReference { TodoReference(url: url, line: todo.line, source: todo.source) }

        /// Where it is under a folder, for To-dos limited to that folder: the folders on the way and its note,
        /// "Challenge Roth 2027 › Logistics", or only its note when that is right in the folder.
        func place(under folder: URL) -> String {
            let top = HiddenFolders.withoutPrivate(folder.standardizedFileURL.path)
            let parent = HiddenFolders.withoutPrivate(url.standardizedFileURL.deletingLastPathComponent().path)
            guard parent.hasPrefix(top + "/") else { return note }
            return (parent.dropFirst(top.count + 1).split(separator: "/").map(String.init) + [note]).joined(separator: " › ")
        }
    }

    /// Every open to-do, by note (most recently changed first) and in each note in order.
    private(set) var items: [Item] = []
    /// True once the to-dos of every note search knows have been read.
    private(set) var isReady = false
    /// Every tag in the notes, in to-dos or not, those in most notes first: what a tag being typed can become.
    @ObservationIgnored private(set) var tags: [NoteTag] = []
    /// Called after the to-dos changed: their notifications are scheduled again.
    @ObservationIgnored var onChange: (() -> Void)?

    /// What each note had, by its address, with the date and size it had then.
    @ObservationIgnored private var cache: [String: Cached] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    /// What to read next: the notes search knows and the folders hidden, and the to-dos in no note.
    @ObservationIgnored private var entries: [String: SearchIndex.Entry] = [:]
    @ObservationIgnored private var hidden: [String] = []
    @ObservationIgnored private var loose: LooseTodos.Snapshot?
    /// The to-dos in no note as `items` has them: the reading of them last finished.
    @ObservationIgnored private var shownLoose: LooseTodos.Snapshot?
    @ObservationIgnored private var isWanted = false
    /// The to-dos in no note are read too: ready only once they have been, or couldn't be (`looseUnread`).
    @ObservationIgnored var waitsForLoose = false
    /// The to-dos in no note couldn't be read yet: their notifications are left as they are until they are.
    @ObservationIgnored private(set) var isLooseUnread = false

    private struct Cached: Sendable {
        var modified: Date?
        var size: Int?
        var todos: [Todo]
        var tags: [NoteTag] = []
    }

    /// Reads the to-dos again from what search knows now. Called whenever it changed: one reading at a time, and after
    /// a burst of changes one for all of them.
    func update(entries: [String: SearchIndex.Entry], hidden: [String], built: Bool) {
        self.entries = entries
        self.hidden = hidden
        if built { buildDone = true }
        isWanted = true
        guard task == nil else { return }
        readNext()
    }

    /// The to-dos in no note couldn't be read, or not yet: the others don't wait for them.
    func looseUnread() {
        guard loose == nil, !isLooseUnread else { return }
        isLooseUnread = true
        isWanted = true
        guard task == nil else { return }
        readNext()
    }

    /// The to-dos in no note were read again.
    func update(loose: LooseTodos.Snapshot) {
        self.loose = loose
        isWanted = true
        guard task == nil else { return }
        readNext()
    }

    @ObservationIgnored private var buildDone = false

    private func readNext() {
        guard isWanted else { return }
        isWanted = false
        let cache = self.cache
        let ready = buildDone && (!waitsForLoose || loose != nil || isLooseUnread)
        let entries = entries, hidden = hidden, loose = loose
        task = Task.detached(priority: .utility) { [weak self] in
            let (items, fresh) = Self.read(entries, hidden: hidden, loose: loose, cache: cache)
            let tags = Self.tags(in: fresh)
            await self?.finished(items, cache: fresh, tags: tags, ready: ready, loose: loose)
        }
    }

    private func finished(_ fresh: [Item], cache: [String: Cached], tags: [NoteTag], ready: Bool, loose: LooseTodos.Snapshot?) {
        task = nil
        self.cache = cache
        self.tags = tags
        shownLoose = loose
        // Their notifications are scheduled from `items` again, now that it has them.
        let wasUnread = isLooseUnread
        if loose != nil { isLooseUnread = false }
        var fresh = fresh
        applyPatches(to: &fresh, read: true)
        let changed = fresh != items
        if changed { items = fresh }
        let becameReady = ready && !isReady
        if becameReady { isReady = true }
        if changed || becameReady || wasUnread != isLooseUnread { onChange?() }
        readNext()
    }

    // MARK: - Changes not yet read

    /// A change Notebook just made to a to-do, shown until its note has been read again.
    private struct Patch {
        var url: URL
        /// The to-do's line before the change.
        var source: String
        var line: Int
        /// When the note had last changed, as read then: a reading with another date has the change, or a later one.
        var modified: Date?
        /// The to-do after the change; nil once it is done or deleted.
        var todo: Todo?
        var until: Date
        /// A to-do Notebook just added: shown until its note is read again, also when the list doesn't have it yet.
        var added: Item?
    }

    @ObservationIgnored private var patches: [Patch] = []

    /// Shows a change to a to-do at once, before its note is read again: what its line says now, and the lines under it
    /// when they changed too; without a line, the to-do was deleted.
    func patch(_ todo: TodoReference, to source: String?, under: [String]?) {
        guard let index = Self.index(of: todo.source, in: todo.url, near: todo.line, among: items) else { return }
        let old = items[index].todo
        let changed = source.flatMap { Self.todo([$0] + (under ?? old.lines.map(\.source)), line: old.line) }
        // One just added and not read yet stays added, as it is now: found by what its line says now too, as it was
        // added saying something else, before you typed in it. Another just added can say the same: it keeps its own.
        func isThis(_ patch: Patch) -> Bool {
            guard FileNode.samePath(patch.url, todo.url) else { return false }
            guard patch.added != nil else { return patch.source == todo.source }
            return patch.line == old.line && (patch.source == todo.source || patch.todo?.source == todo.source)
        }
        var added = patches.first(where: isThis)?.added
        added?.todo = changed ?? old
        patches.removeAll(where: isThis)
        patches.append(Patch(url: todo.url, source: todo.source, line: old.line, modified: items[index].modified,
                             todo: changed, until: .now.addingTimeInterval(10), added: added))
        show()
    }

    /// Shows a to-do Notebook just added at once, before its note is read again: after the others of its note. It goes
    /// once a reading of the note after the one shown now has it.
    func add(_ item: Item) {
        var item = item
        item.modified = item.isLoose ? shownLoose?.modified : items.first { FileNode.samePath($0.url, item.url) }?.modified ?? item.modified
        patches.removeAll { FileNode.samePath($0.url, item.url) && $0.source == item.todo.source && $0.line == item.todo.line }
        patches.append(Patch(url: item.url, source: item.todo.source, line: item.todo.line, modified: item.modified, todo: item.todo,
                             until: .now.addingTimeInterval(10), added: item))
        show()
    }

    private func show() {
        var changed = items
        applyPatches(to: &changed)
        guard changed != items else { return }
        items = changed
        onChange?()
    }

    /// A change that couldn't be written: the note, read again, shows what is there.
    func unpatch(_ todo: TodoReference) {
        patches.removeAll { FileNode.samePath($0.url, todo.url) && $0.source == todo.source }
    }

    /// The changes in `items` that a reading may not have caught up with yet.
    /// `read`: `items` is what a reading of the notes found, not what shows.
    private func applyPatches(to items: inout [Item], read: Bool = false) {
        let loose = shownLoose
        patches.removeAll { patch in
            if patch.until < .now { return true }
            // One just added goes once a reading has it as it is now: a reading begun before its line was written is
            // of a note changed since, without it. Deleted before its note was read, it goes once a reading no longer
            // has it: one begun before the deletion has it, with a date its note never had while it was shown.
            if let added = patch.added {
                guard read else { return false }
                guard let todo = patch.todo else {
                    return !items.contains { FileNode.samePath($0.url, added.url) && $0.todo.source == patch.source && $0.todo.line == patch.line }
                }
                return items.contains { FileNode.samePath($0.url, added.url) && $0.todo.source == todo.source }
            }
            // Read again since the change: the note says what it says now.
            return items.contains { FileNode.samePath($0.url, patch.url) && $0.modified != patch.modified }
                || loose.map { FileNode.samePath($0.url, patch.url) && $0.modified != patch.modified } == true
        }
        for patch in patches {
            // One just added is where it was added: two added a moment apart can say the same, without words yet.
            let found = patch.added == nil ? Self.index(of: patch.source, in: patch.url, near: patch.line, among: items)
                : items.firstIndex { FileNode.samePath($0.url, patch.url) && $0.todo.source == patch.source && $0.todo.line == patch.line }
            guard let index = found else {
                if var added = patch.added, let todo = patch.todo {
                    added.todo = todo
                    let after = items.lastIndex { FileNode.samePath($0.url, added.url) }.map { $0 + 1 }
                    items.insert(added, at: after ?? (added.isLoose ? items.endIndex : 0))
                }
                continue
            }
            if let todo = patch.todo { items[index].todo = todo } else { items.remove(at: index) }
        }
    }

    private static func index(of source: String, in url: URL, near line: Int, among items: [Item]) -> Int? {
        items.indices.filter { FileNode.samePath(items[$0].url, url) && items[$0].todo.source == source }
            .min { abs(items[$0].todo.line - line) < abs(items[$1].todo.line - line) }
    }

    /// An open to-do made of its line and the lines under it, read on their own: nil once it is done.
    nonisolated static func todo(_ lines: [String], line: Int) -> Todo? {
        guard let first = lines.first else { return nil }
        // Without the to-do's indent, which on its own would make it code.
        let indent = String(first.prefix { $0 == " " || $0 == "\t" })
        let alone = lines.map { $0.hasPrefix(indent) ? String($0.dropFirst(indent.count)) : $0.trimmingCharacters(in: .whitespaces) }
        guard var todo = Todos.open(in: alone.joined(separator: "\n")).first, todo.line == 0 else { return nil }
        todo.line = line
        todo.source = first
        for index in todo.lines.indices where index + 1 < lines.count {
            let original = lines[index + 1]
            let removed = original.count - alone[index + 1].count
            todo.lines[index].source = original
            todo.lines[index].prefix = String(original.prefix(removed)) + todo.lines[index].prefix
        }
        return todo
    }

    /// A note's open to-dos and its tags, from one reading of it; most notes have neither, and aren't read.
    nonisolated private static func todosAndTags(in text: String, syntax: NoteSyntax) -> ([Todo], [NoteTag]) {
        let mayHaveTodos = Todos.mayHaveOpen(text), mayHaveTags = syntax == .markdown && NoteTags.mayHave(text)
        guard mayHaveTodos || mayHaveTags else { return ([], []) }
        let document = MarkdownParser.parse(text, syntax: syntax)
        return (mayHaveTodos ? Todos.open(in: document, string: text as NSString) : [], mayHaveTags ? NoteTags.all(in: document) : [])
    }

    /// The tags of the notes read, those in most notes first, then by name.
    nonisolated private static func tags(in notes: [String: Cached]) -> [NoteTag] {
        var counts: [NoteTag: Int] = [:]
        for note in notes.values {
            for tag in note.tags { counts[tag, default: 0] += 1 }
        }
        return counts.sorted { a, b in
            a.value != b.value ? a.value > b.value : a.key.name.localizedStandardCompare(b.key.name) == .orderedAscending
        }.map(\.key)
    }

    nonisolated private static func read(_ entries: [String: SearchIndex.Entry], hidden: [String], loose: LooseTodos.Snapshot?,
                                         cache: [String: Cached]) -> ([Item], [String: Cached]) {
        var fresh: [String: Cached] = [:]
        var notes: [(entry: SearchIndex.Entry, todos: [Todo])] = []
        // The locations' notes: not those kept on their own, which search has too (`SearchIndex.files`).
        for (path, entry) in entries where entry.kind == .note && entry.locationID != SearchIndex.filesID {
            guard let text = entry.text, !SearchIndex.isHidden(path, in: hidden) else { continue }
            let read: Cached
            if let kept = cache[path], kept.modified == entry.modified, kept.size == entry.size {
                read = kept
            } else {
                let (todos, tags) = Self.todosAndTags(in: text, syntax: NoteSyntax(url: entry.url))
                read = Cached(modified: entry.modified, size: entry.size, todos: todos, tags: tags)
            }
            fresh[path] = read
            if !read.todos.isEmpty { notes.append((entry, read.todos)) }
        }
        notes.sort { a, b in
            let aDate = a.entry.modified ?? .distantPast, bDate = b.entry.modified ?? .distantPast
            return aDate != bDate ? aDate > bDate : a.entry.path < b.entry.path
        }
        var items = notes.flatMap { note in
            note.todos.map { Item(url: note.entry.url, note: note.entry.name, modified: note.entry.modified, todo: $0) }
        }
        // Those in no note after them, in the order they were added.
        if let loose {
            let key = "\u{0}loose\u{0}" + loose.url.path
            let todos: [Todo]
            if let kept = cache[key], kept.modified == loose.modified, kept.size == loose.text.utf8.count {
                todos = kept.todos
            } else {
                todos = Todos.open(in: loose.text)
            }
            fresh[key] = Cached(modified: loose.modified, size: loose.text.utf8.count, todos: todos)
            items += todos.map { Item(url: loose.url, note: "", modified: loose.modified, todo: $0, isLoose: true) }
        }
        return (items, fresh)
    }
}

/// A to-do somewhere in a note: the note, its line then, and what that line said, to find it again after the note changed.
struct TodoReference: Hashable, Identifiable, Sendable {
    var url: URL
    var line: Int
    var source: String

    var id: String { url.path + "\u{0}\(line)\u{0}" + source }
}

/// A note with a reminder, as To-dos shows it among the to-dos.
struct NoteReminderRow: Hashable {
    var reminder: Reminder
    var url: URL?
    var name: String
}

/// A row of To-dos: an open to-do, or a note with a reminder.
enum TodoRow: Identifiable, Hashable {
    case todo(TodoList.Item)
    case note(NoteReminderRow)

    var id: String {
        switch self {
        case .todo(let item): item.id
        case .note(let note): "note\u{0}" + note.reminder.id.uuidString
        }
    }

    /// Whether it is in a folder or a folder in it. One in no note is in none.
    func isInside(_ folder: URL) -> Bool {
        switch self {
        case .todo(let item): !item.isLoose && FileNode.isSameOrInside(item.url, folder)
        case .note(let note): note.url.map { FileNode.isSameOrInside($0, folder) } ?? false
        }
    }

    /// When it is due: a to-do's day (its start) or time, a note's time.
    /// The name of the note it is in, by which rows sort within a group; to-dos in no note go last.
    var noteName: String {
        let url: URL? = switch self {
        case .todo(let item): item.isLoose ? nil : item.url
        case .note(let note): note.url
        }
        return url?.deletingPathExtension().lastPathComponent ?? "\u{10FFFF}"
    }

    var date: Date? {
        switch self {
        case .todo(let item): item.todo.due?.date()
        case .note(let note): note.reminder.date
        }
    }

    var hasTime: Bool {
        switch self {
        case .todo(let item): item.todo.due?.hasTime ?? false
        case .note(let note): note.reminder.date != nil
        }
    }

    var isOverdue: Bool {
        switch self {
        case .todo(let item): item.todo.due?.isOverdue() ?? false
        case .note(let note): note.reminder.isOverdue
        }
    }

    var place: TodoPlace? {
        switch self {
        case .todo(let item): item.todo.place
        case .note(let note): note.reminder.place
        }
    }

    /// A to-do's tags; a note with a reminder has none.
    var tags: [NoteTag] {
        if case .todo(let item) = self { item.todo.tags } else { [] }
    }
}

/// How To-dos groups the to-dos: by their tags, or by when they are due.
public enum TodoGrouping: String, CaseIterable, Identifiable, Sendable {
    case tag, date

    public var id: Self { self }

    public var title: String {
        switch self {
        case .tag: "Tag"
        case .date: "Date"
        }
    }
}

/// A group of To-dos. By date: what is overdue, today's, tomorrow's, the rest of the coming week's, later ones, and
/// those without a date. By tag: those without a tag, then one group for each tag.
struct TodoSection: Identifiable, Hashable {
    enum Kind: Hashable, Comparable {
        case overdue, today, tomorrow, week, later, someday
        /// The to-dos without a tag: first, without a heading.
        case untagged
        /// The to-dos with the tag, as it is first written.
        case tag(NoteTag)

        static let dates: [Kind] = [.overdue, .today, .tomorrow, .week, .later, .someday]

        /// Names the group across updates.
        var key: String {
            switch self {
            case .overdue: "overdue"
            case .today: "today"
            case .tomorrow: "tomorrow"
            case .week: "week"
            case .later: "later"
            case .someday: "someday"
            case .untagged: "untagged"
            case .tag(let tag): "tag:" + tag.key
            }
        }

        /// A row's id in the group: by tag a row can be in more than one.
        func slot(_ rowID: String) -> String { key + "\u{0}" + rowID }

        var tag: NoteTag? { if case .tag(let tag) = self { tag } else { nil } }
        var isByTag: Bool { tag != nil || self == .untagged }

        private var rank: Int {
            switch self {
            case .overdue: 0
            case .today: 1
            case .tomorrow: 2
            case .week: 3
            case .later: 4
            case .someday: 5
            case .untagged: 6
            case .tag: 7
            }
        }

        static func < (a: Kind, b: Kind) -> Bool {
            if let x = a.tag, let y = b.tag { return x.name.localizedStandardCompare(y.name) == .orderedAscending }
            return a.rank < b.rank
        }
    }

    var kind: Kind
    var rows: [TodoRow]
    var id: Kind { kind }

    /// Its heading: none for the to-dos without a tag.
    var title: String {
        switch kind {
        case .overdue: "Overdue"
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .week: "Next 7 Days"
        case .later: "Later"
        case .someday: "No Date"
        case .untagged: ""
        case .tag(let tag): tag.name
        }
    }

    /// The day a to-do dragged into the group gets: today, tomorrow, the first day after tomorrow, a week and a day
    /// from now; none for No Date. Nil for Overdue, where nothing can go. A group of a tag, or of none, has nothing to
    /// do with the day: a to-do added there has none.
    static func day(for kind: Kind, now: Date = .now, calendar: Calendar = .current) -> Date?? {
        let today = calendar.startOfDay(for: now)
        func inDays(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: days, to: today) }
        switch kind {
        case .overdue: return nil
        case .today: return .some(today)
        case .tomorrow: return .some(inDays(1))
        case .week: return .some(inDays(2))
        case .later: return .some(inDays(8))
        case .someday, .untagged, .tag: return .some(nil)
        }
    }
}

enum TodoGroups {
    /// The groups that have something in them, in order. By date, dated rows go by their time (a day without a time
    /// first on its day), then by the name of their note; the rest by the name of their note. By tag, the rows without
    /// a tag come first, then a group for each tag by its name, a row with two tags in both; in each the rows go by the
    /// name of their note.
    static func sections(todos: [TodoList.Item], notes: [NoteReminderRow], in folder: URL? = nil, grouping: TodoGrouping = .date,
                         now: Date = .now, calendar: Calendar = .current) -> [TodoSection] {
        let rows = (notes.map(TodoRow.note) + todos.map(TodoRow.todo)).filter { folder.map($0.isInside) ?? true }
        if grouping == .tag { return byTag(rows) }
        var groups: [TodoSection.Kind: [TodoRow]] = [:]
        for row in rows {
            groups[kind(of: row, now: now, calendar: calendar), default: []].append(row)
        }
        return TodoSection.Kind.dates.compactMap { kind in
            guard var rows = groups[kind] else { return nil }
            // Stable: rows of one note keep their order in it.
            rows = rows.enumerated().sorted { a, b in
                if kind != .someday {
                    let aDay = calendar.startOfDay(for: a.element.date ?? now), bDay = calendar.startOfDay(for: b.element.date ?? now)
                    if aDay != bDay { return aDay < bDay }
                    if a.element.hasTime != b.element.hasTime { return !a.element.hasTime }
                    if a.element.date != b.element.date { return (a.element.date ?? now) < (b.element.date ?? now) }
                }
                let order = a.element.noteName.localizedStandardCompare(b.element.noteName)
                if order != .orderedSame { return order == .orderedAscending }
                return a.offset < b.offset
            }.map(\.element)
            return TodoSection(kind: kind, rows: rows)
        }
    }

    /// The groups by tag, their rows by note and then by line. A tag's heading is as it is first written, in the
    /// order the rows go.
    private static func byTag(_ rows: [TodoRow]) -> [TodoSection] {
        func line(_ row: TodoRow) -> Int { if case .todo(let item) = row { item.todo.line } else { -1 } }
        let ordered = rows.enumerated().sorted { a, b in
            let order = a.element.noteName.localizedStandardCompare(b.element.noteName)
            if order != .orderedSame { return order == .orderedAscending }
            return line(a.element) != line(b.element) ? line(a.element) < line(b.element) : a.offset < b.offset
        }.map(\.element)
        var untagged: [TodoRow] = []
        var tagged: [NoteTag: [TodoRow]] = [:]
        var spelled: [NoteTag: NoteTag] = [:]
        for row in ordered {
            if row.tags.isEmpty { untagged.append(row) }
            for tag in row.tags {
                if spelled[tag] == nil { spelled[tag] = tag }
                tagged[tag, default: []].append(row)
            }
        }
        let tags = tagged.map { TodoSection(kind: .tag(spelled[$0.key] ?? $0.key), rows: $0.value) }.sorted { $0.kind < $1.kind }
        return (untagged.isEmpty ? [] : [TodoSection(kind: .untagged, rows: untagged)]) + tags
    }

    /// A row ticked a moment ago, which its group no longer has, back in it where it was while it shows ticked: after
    /// the nearest row that was above it then (`order`) and is still there, or first.
    static func keep(_ row: TodoRow, in rows: inout [TodoRow], order: [String]) {
        let ids = rows.map(\.id)
        let index = order.prefix { $0 != row.id }.reversed().lazy.compactMap { ids.firstIndex(of: $0) }.first.map { $0 + 1 } ?? 0
        rows.insert(row, at: index)
    }

    static func kind(of row: TodoRow, now: Date, calendar: Calendar) -> TodoSection.Kind {
        guard let date = row.date else { return .someday }
        let overdue: Bool = switch row {
        case .todo(let item): item.todo.due?.isOverdue(at: now, calendar: calendar) ?? false
        case .note(let note): (note.reminder.date ?? .distantFuture) <= now
        }
        if overdue { return .overdue }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .tomorrow
        case 2...7: return .week
        default: return .later
        }
    }
}
