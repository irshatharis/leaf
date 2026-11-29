import Foundation

/// A tag, as Obsidian writes one in a note: `#name` after the start of a line or a space, of letters, digits, `_`, `-`
/// and `/` (a tag inside another: `#work/meetings`), and not only digits. Its case doesn't matter: `#Personal` and
/// `#personal` are one tag.
public struct NoteTag: Hashable, Sendable {
    /// As written, without the `#`.
    public var name: String

    public init(_ name: String) {
        self.name = name
    }

    /// What tags are told apart by.
    public var key: String { name.lowercased() }

    public static func == (a: NoteTag, b: NoteTag) -> Bool { a.key == b.key }
    public func hash(into hasher: inout Hasher) { hasher.combine(key) }

    /// This tag, or a tag inside it: `#work` holds `#work/meetings`.
    func holds(_ other: NoteTag) -> Bool { other.key == key || other.key.hasPrefix(key + "/") }

    /// The tags by their names, as Finder sorts names.
    static func sorted(_ tags: some Sequence<NoteTag>) -> [NoteTag] {
        tags.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Reads and writes the tags in a note.
enum NoteTags {
    // MARK: - Reading

    /// The tag written at `i`, a `#`, in `range` of a line: right after the start of the range or a space. Parsed
    /// with the rest of the line's Markdown (`InlineParser`), which has already taken code, links and addresses, so
    /// a `#` in them is no tag.
    static func span(_ u: [UInt16], at i: Int, in range: NSRange) -> InlineSpan? {
        guard u[i] == 35, i == range.location || isSpace(u[i - 1]) else { return nil }
        var end = i + 1
        var hasNonDigit = false
        while end < range.upperBound, isNameCharacter(u[end]) {
            if !(48...57).contains(u[end]) { hasNonDigit = true }
            end += 1
        }
        guard end > i + 1, hasNonDigit else { return nil }
        let whole = NSRange(location: i, length: end - i)
        let name = String(decoding: u[(i + 1)..<end], as: UTF16.self)
        return InlineSpan(kind: .tag(name), range: whole, markers: [], content: whole)
    }

    /// Letters and digits of any script, `_`, `-` and `/`.
    static func isNameCharacter(_ c: UInt16) -> Bool {
        switch c {
        case 48...57, 65...90, 97...122, 95, 45, 47: return true
        case 0..<128: return false
        default:
            guard let scalar = UnicodeScalar(c) else { return false }
            return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
        }
    }

    static func isSpace(_ c: UInt16) -> Bool {
        c == 32 || c == 9 || c == 0xA0 || c == 0x3000
    }

    /// The tags on a parsed line, in order, once each.
    static func tags(on line: MarkdownLine) -> [NoteTag] {
        var seen = Set<NoteTag>()
        return line.spans.compactMap { span in
            guard case .tag(let name) = span.kind, seen.insert(NoteTag(name)).inserted else { return nil }
            return NoteTag(name)
        }
    }

    /// The tags in a note, in order, once each.
    static func all(in document: MarkdownDocument) -> [NoteTag] {
        var seen = Set<NoteTag>()
        var tags: [NoteTag] = []
        for line in document.lines {
            for span in line.spans {
                guard case .tag(let name) = span.kind, seen.insert(NoteTag(name)).inserted else { continue }
                tags.append(NoteTag(name))
            }
        }
        return tags
    }

    /// Whether a note may have a tag: a `#` after the start of a line or a space and before a letter, digit or `_`.
    /// This runs over every note there is, so it only looks at bytes; a heading's `# ` isn't one.
    static func mayHave(_ markdown: String) -> Bool {
        var markdown = markdown
        return markdown.withUTF8 { bytes in
            let count = bytes.count
            var index = 0
            while index + 1 < count {
                defer { index += 1 }
                guard bytes[index] == 0x23 else { continue }
                let before = index == 0 ? 0x0A : bytes[index - 1]
                guard before == 0x0A || before == 0x20 || before == 0x09 || before == 0x0D else { continue }
                let next = bytes[index + 1]
                if next >= 0x80 || next == 0x5F || (0x30...0x39).contains(next) || (0x41...0x5A).contains(next) || (0x61...0x7A).contains(next) {
                    return true
                }
            }
            return false
        }
    }

    /// A name typed for a new tag, as a tag can have it: without the `#` in front, spaces as `-`, and without what a
    /// tag can't hold. Nil when nothing of it can be a tag.
    static func name(from typed: String) -> String? {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix("#") { name.removeFirst() }
        name = name.split(whereSeparator: \.isWhitespace).joined(separator: "-")
        let units = name.utf16.filter(isNameCharacter)
        guard units.contains(where: { !(48...57).contains($0) }) else { return nil }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: - Typing

    /// The tag being typed before the caret: where its name starts, after the `#`, and the name so far. Only from a `#`
    /// at the start of the line or after a space, with a letter right after it: `# ` makes a heading, `#1` is a number.
    static func typing(in text: NSString, caret: Int, lineStart: Int) -> (anchor: Int, query: String)? {
        guard caret <= text.length else { return nil }
        var start = caret
        while start > lineStart, isNameCharacter(text.character(at: start - 1)) { start -= 1 }
        guard start < caret, start > lineStart, text.character(at: start - 1) == 35 else { return nil }
        let hash = start - 1
        guard hash == lineStart || isSpace(text.character(at: hash - 1)) else { return nil }
        guard let first = UnicodeScalar(text.character(at: start)), first.properties.isAlphabetic else { return nil }
        return (start, text.substring(with: NSRange(location: start, length: caret - start)))
    }

    // MARK: - Writing

    /// The change that gives a to-do's line `adding` and takes `removing` away: the range of `text` to replace and
    /// what goes there. A tag taken away goes with the space in front of it. A tag added in the place of one taken
    /// away goes where that one was; else after the words, before the date and the other marks. Nil when nothing
    /// changes.
    static func change(in text: NSString, line: MarkdownLine, adding: NoteTag?, removing: [NoteTag]) -> (range: NSRange, replacement: String)? {
        let content = line.content
        let current = text.substring(with: content) as NSString
        let tagSpans = line.spans.filter { if case .tag = $0.kind { true } else { false } }
        let has = Set(tagSpans.compactMap { span -> NoteTag? in if case .tag(let name) = span.kind { NoteTag(name) } else { nil } })
        var adding = adding.flatMap { has.contains($0) ? nil : $0 }
        var edits: [(range: NSRange, text: String)] = []
        for span in tagSpans {
            guard case .tag(let name) = span.kind, removing.contains(NoteTag(name)) else { continue }
            let range = span.range.shifted(by: -content.location)
            if let tag = adding {
                edits.append((range, "#" + tag.name))
                adding = nil
                continue
            }
            var start = range.location, end = range.upperBound
            while start > 0, isSpace(current.character(at: start - 1)) { start -= 1 }
            if start == 0 { while end < current.length, isSpace(current.character(at: end)) { end += 1 } }
            edits.append((NSRange(location: start, length: end - start), ""))
        }
        if let tag = adding {
            let mark = line.spans.first { if case .todoMark = $0.kind { true } else { false } }
            var at = mark.map { $0.range.location - content.location } ?? endOfWords(current)
            while at > 0, isSpace(current.character(at: at - 1)) { at -= 1 }
            edits.append((NSRange(location: at, length: 0), (at == 0 ? "" : " ") + "#" + tag.name + (at == 0 && current.length > 0 ? " " : "")))
        }
        let words = NSMutableString(string: current)
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) { words.replaceCharacters(in: edit.range, with: edit.text) }
        return Todos.smallestChange(from: current as String, to: words as String, at: content.location)
    }

    /// Where the words of a line end: before a block link (`^id`) and the spaces at the end.
    private static func endOfWords(_ words: NSString) -> Int {
        let link = words.range(of: "[ \\t]+\\^[A-Za-z0-9-]+[ \\t]*$", options: .regularExpression)
        var end = link.location == NSNotFound ? words.length : link.location
        while end > 0, isSpace(words.character(at: end - 1)) { end -= 1 }
        return end
    }

    /// A note's text with a tag renamed, and the tags inside it with it (`#work/a` with `#work`), wherever it is
    /// written, in any case. `only`, for Undo: the tags to rename, counted among those `old` holds in order, and what
    /// each was. With the text, the tags renamed, counted among those `new` holds after, and what each was; and the
    /// changes made, from the first. Nil when there was none to rename.
    static func renaming(_ old: NoteTag, to new: String, in text: String, syntax: NoteSyntax = .markdown,
                         only: [Int: String]? = nil) -> (text: String, renamed: [Int: String], changes: [(range: NSRange, replacement: String)])? {
        guard syntax == .markdown, text.range(of: "#" + old.name, options: .caseInsensitive) != nil else { return nil }
        let document = MarkdownParser.parse(text, syntax: syntax)
        let string = text as NSString
        let target = NoteTag(new)
        var changes: [(range: NSRange, name: String)] = []
        var renamed: [Int: String] = [:]
        var counted = 0, countedAfter = 0
        for line in document.lines {
            for span in line.spans {
                guard case .tag(let name) = span.kind else { continue }
                let tag = NoteTag(name)
                var result = tag
                if old.holds(tag) {
                    let renamedTo = if let only { only[counted] } else { new + String(name.dropFirst(old.name.count)) }
                    if let renamedTo {
                        result = NoteTag(renamedTo)
                        changes.append((span.range, result.name))
                        if target.holds(result) { renamed[countedAfter] = name }
                    }
                    counted += 1
                }
                if target.holds(result) { countedAfter += 1 }
            }
        }
        let edits = changes.map { (range: $0.range, replacement: "#" + $0.name) }.filter { string.substring(with: $0.range) != $0.replacement }
        guard !edits.isEmpty else { return nil }
        let changed = NSMutableString(string: string)
        for edit in edits.reversed() { changed.replaceCharacters(in: edit.range, with: edit.replacement) }
        return (changed as String, renamed, edits)
    }
}
