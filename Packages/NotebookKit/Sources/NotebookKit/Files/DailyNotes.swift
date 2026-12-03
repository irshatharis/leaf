import Foundation

/// Where daily notes go and what they are called, as Obsidian's Daily notes plugin sets them: a folder in a location,
/// a Moment.js date format (slashes in it make folders), a template, and whether today's note opens at launch.
public struct DailyNotes: Codable, Equatable, Sendable {
    /// The location's folder, by path.
    public var location: String
    /// The folder in the location, as typed: "daily-notes", "Journal/Daily", or empty for the location's top.
    public var folder: String
    /// Empty is the standard format, as in Obsidian.
    public var format: String
    /// A note in the location, as typed; ".md" when it has no extension, as in Obsidian.
    public var template: String?
    public var opensOnStartup: Bool

    public static let standardFormat = "YYYY-MM-DD"

    /// What a new user has: a folder "Daily Notes" at the top of the first location.
    static func standard(in location: URL) -> DailyNotes {
        DailyNotes(location: location.standardizedFileURL.path, folder: "Daily Notes", format: standardFormat, template: nil, opensOnStartup: false)
    }

    var locationURL: URL { URL(fileURLWithPath: location, isDirectory: true).standardizedFileURL }

    var folderURL: URL {
        let relative = Self.trimmed(folder)
        return relative.isEmpty ? locationURL : locationURL.appendingPathComponent(relative, isDirectory: true)
    }

    var templateURL: URL? {
        guard let template, !Self.trimmed(template).isEmpty else { return nil }
        let path = Self.trimmed(template)
        let file = (path as NSString).pathExtension.lowercased() == "md" ? path : path + ".md"
        return locationURL.appendingPathComponent(file)
    }

    var dateFormat: MomentFormat { MomentFormat(format.trimmingCharacters(in: .whitespaces).isEmpty ? Self.standardFormat : format) }

    /// The note of a day: the date as the format writes it, in the folder.
    func url(for date: Date, calendar: Calendar = .current) -> URL {
        folderURL.appendingPathComponent(Self.trimmed(dateFormat.string(from: date, calendar: calendar)) + ".md")
    }

    /// The day a file is the daily note of, read back from its path in the folder; nil for any other file.
    func date(from url: URL, calendar: Calendar = .current) -> Date? {
        let folder = HiddenFolders.withoutPrivate(folderURL.path)
        let path = HiddenFolders.withoutPrivate(url.standardizedFileURL.path)
        guard path.hasPrefix(folder + "/"), (path as NSString).pathExtension.lowercased() == "md" else { return nil }
        let relative = String(path.dropFirst(folder.count + 1).dropLast(3))
        return dateFormat.date(from: relative, calendar: calendar)
    }

    /// Where a file is in the location: "daily-notes/2026-11-29.md".
    func relativePath(of url: URL) -> String {
        String(url.standardizedFileURL.path.dropFirst(locationURL.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func trimmed(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "/")))
    }

    // MARK: - Where they are set

    /// The daily notes in use: those you set while their location is open, else Obsidian's of the first location that
    /// has them, else the standard ones in the first location.
    static func resolved(saved: DailyNotes?, locations: [URL]) -> DailyNotes? {
        if let saved, locations.contains(where: { FileNode.samePath($0, saved.locationURL) }) { return saved }
        for location in locations {
            if let imported = obsidian(in: location) { return imported }
        }
        return locations.first.map(standard(in:))
    }

    /// The daily notes a location has, found rather than typed: Obsidian's settings of a vault, else the folder whose
    /// notes are most often named by the standard date, the location's top or a folder at its top, else the standard
    /// ones. Reads the disk, so off the main thread.
    static func detected(in location: URL) -> DailyNotes {
        if let imported = obsidian(in: location) { return imported }
        let date = MomentFormat(standardFormat)
        func count(in folder: URL) -> Int {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.lazy.map { NoteHistory.realName(of: $0) }
                .filter { $0.count == 13 && $0.hasSuffix(".md") && date.date(from: String($0.dropLast(3))) != nil }.count
        }
        let folders = (try? FileManager.default.contentsOfDirectory(at: location, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles))?
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent).sorted() ?? []
        var best = (folder: "", count: count(in: location))
        for folder in folders {
            let found = count(in: location.appendingPathComponent(folder, isDirectory: true))
            if found > best.count { best = (folder, found) }
        }
        guard best.count > 0 else { return standard(in: location) }
        return DailyNotes(location: location.standardizedFileURL.path, folder: best.folder, format: standardFormat, template: nil, opensOnStartup: false)
    }

    /// Obsidian's Daily notes settings of a vault, from `.obsidian/daily-notes.json`; nil when it has none.
    static func obsidian(in location: URL) -> DailyNotes? {
        let file = location.appendingPathComponent(".obsidian/daily-notes.json")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return obsidian(data, in: location)
    }

    static func obsidian(_ data: Data, in location: URL) -> DailyNotes? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let template = (json["template"] as? String).map(trimmed)
        return DailyNotes(location: location.standardizedFileURL.path, folder: trimmed(json["folder"] as? String ?? ""),
                          format: json["format"] as? String ?? "", template: template?.isEmpty == false ? template : nil,
                          opensOnStartup: json["autorun"] as? Bool ?? false)
    }

    // MARK: - Templates

    /// A template's text for a note, with `{{date}}`, `{{time}}` and `{{title}}` filled in, and `{{date:FORMAT}}` and
    /// `{{time:FORMAT}}` in a format of their own, as Obsidian fills them.
    func render(_ template: String, date: Date, calendar: Calendar = .current) -> String {
        let title = url(for: date, calendar: calendar).deletingPathExtension().lastPathComponent
        let text = template as NSString
        var result = ""
        var last = 0
        for match in Self.variable.matches(in: template, range: NSRange(location: 0, length: text.length)) {
            result += text.substring(with: NSRange(location: last, length: match.range.location - last))
            last = match.range.upperBound
            let name = text.substring(with: match.range(at: 1)).lowercased()
            let custom = match.range(at: 2).location == NSNotFound ? nil : text.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            switch name {
            case "title": result += title
            case "time": result += MomentFormat(custom ?? "HH:mm").string(from: date, calendar: calendar)
            default: result += (custom.map(MomentFormat.init) ?? dateFormat).string(from: date, calendar: calendar)
            }
        }
        return result + text.substring(from: last)
    }

    private static let variable = try! NSRegularExpression(pattern: #"\{\{\s*(date|time|title)\s*(?::([^}]*))?\}\}"#, options: .caseInsensitive)

    /// The line a new note's caret goes to: the empty line under the template's first heading, where the day's first
    /// words go, else the end.
    static func caretLine(in text: String) -> Int {
        let lines = text.components(separatedBy: "\n")
        if let heading = lines.firstIndex(where: { $0.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil }),
           heading + 1 < lines.count, lines[heading + 1].trimmingCharacters(in: .whitespaces).isEmpty {
            return heading + 1
        }
        return lines.count - 1
    }

    // MARK: - Previous and next

    enum Direction: Sendable { case previous, next }

    /// The nearest note before or after a day among `notes`, skipping days without one.
    static func neighbor(of date: Date, _ direction: Direction, among notes: [(date: Date, url: URL)], calendar: Calendar = .current) -> URL? {
        let day = calendar.startOfDay(for: date)
        switch direction {
        case .previous: return notes.filter { $0.date < day }.max { $0.date < $1.date }?.url
        case .next: return notes.filter { $0.date > day }.min { $0.date < $1.date }?.url
        }
    }

    /// Every daily note in the folder and the folders the format makes, also those iCloud only has a stand-in of, by
    /// their own names.
    func notes(calendar: Calendar = .current) -> [(date: Date, url: URL)] {
        guard let paths = FileManager.default.enumerator(atPath: folderURL.path) else { return [] }
        // Only as deep as the format makes folders: daily notes at the top of a whole iCloud Drive don't read all of it.
        let depth = Self.trimmed(dateFormat.string(from: Date(), calendar: calendar)).filter { $0 == "/" }.count
        var notes: [(date: Date, url: URL)] = []
        for case let path as String in paths {
            if paths.level > depth, paths.fileAttributes?[.type] as? FileAttributeType == .typeDirectory { paths.skipDescendants() }
            let name = NoteHistory.realName(of: (path as NSString).lastPathComponent)
            let url = folderURL.appendingPathComponent((path as NSString).deletingLastPathComponent).appendingPathComponent(name)
            if let date = date(from: url, calendar: calendar) { notes.append((date, url)) }
        }
        return notes
    }
}

/// A Moment.js date format, the subset Obsidian's daily notes use: YYYY, YY, MMMM, MMM, MM, M, Do, DD, D, dddd, ddd,
/// HH, mm, ss, `[literal]` text in brackets, and anything else as it is. Read by a table of its own, so Foundation's
/// different letters (where "DD" is the day of the year) never come into it.
struct MomentFormat: Equatable, Sendable {
    enum Part: Equatable, Sendable {
        case literal(String)
        case token(String)
    }

    let parts: [Part]

    init(_ format: String) {
        var parts: [Part] = []
        var rest = Substring(format)
        func add(_ literal: some StringProtocol) {
            if case .literal(let before) = parts.last { parts[parts.count - 1] = .literal(before + literal) } else { parts.append(.literal(String(literal))) }
        }
        while let first = rest.first {
            if first == "[", let close = rest.firstIndex(of: "]") {
                add(rest[rest.index(after: rest.startIndex)..<close])
                rest = rest[rest.index(after: close)...]
            } else if let token = Self.tokens.first(where: { rest.hasPrefix($0.symbol) }) {
                parts.append(.token(token.symbol))
                rest = rest.dropFirst(token.symbol.count)
            } else {
                add(String(first))
                rest = rest.dropFirst()
            }
        }
        self.parts = parts
    }

    func string(from date: Date, calendar: Calendar = .current) -> String {
        let fields = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute, .second], from: date)
        return parts.map { part in
            switch part {
            case .literal(let text): text
            case .token(let symbol): Self.token(symbol).write(fields, calendar)
            }
        }.joined()
    }

    /// The day a text written in this format is of: nil unless it has a year, a month and a day and writing that day
    /// gives the same text again, so "2026-02-30" and a weekday that is wrong aren't days.
    func date(from text: String, calendar: Calendar = .current) -> Date? {
        var pattern = "^"
        var readers: [Token] = []
        for part in parts {
            switch part {
            case .literal(let text): pattern += NSRegularExpression.escapedPattern(for: text)
            case .token(let symbol):
                let token = Self.token(symbol)
                pattern += "(" + token.pattern(calendar) + ")"
                readers.append(token)
            }
        }
        guard let regex = try? NSRegularExpression(pattern: pattern + "$", options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        var fields = DateComponents()
        for (number, token) in readers.enumerated() {
            token.read((text as NSString).substring(with: match.range(at: number + 1)), &fields, calendar)
        }
        guard fields.year != nil, fields.month != nil, fields.day != nil, let date = calendar.date(from: fields) else { return nil }
        return string(from: date, calendar: calendar) == text ? date : nil
    }

    /// One token: how it writes a date, what it looks like, and what reading it tells.
    struct Token: Sendable {
        let symbol: String
        let write: @Sendable (DateComponents, Calendar) -> String
        let pattern: @Sendable (Calendar) -> String
        let read: @Sendable (String, inout DateComponents, Calendar) -> Void
    }

    private static func token(_ symbol: String) -> Token { tokens.first { $0.symbol == symbol }! }

    private static func number(_ value: Int?, digits: Int) -> String {
        let text = String(value ?? 0)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }

    private static func names(_ names: [String]) -> String {
        names.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    }

    private static func index(of name: String, in names: [String]) -> Int? {
        names.firstIndex { $0.compare(name, options: .caseInsensitive) == .orderedSame }.map { $0 + 1 }
    }

    private static func ordinal(_ day: Int) -> String {
        let suffix = switch (day % 10, day % 100) {
        case (_, 11...13): "th"
        case (1, _): "st"
        case (2, _): "nd"
        case (3, _): "rd"
        default: "th"
        }
        return "\(day)\(suffix)"
    }

    private static let ignore: @Sendable (String, inout DateComponents, Calendar) -> Void = { _, _, _ in }

    /// Longest first, so "MMMM" isn't read as two "MM".
    static let tokens: [Token] = [
        Token(symbol: "YYYY", write: { f, _ in number(f.year, digits: 4) }, pattern: { _ in #"\d{4}"# }, read: { t, f, _ in f.year = Int(t) }),
        Token(symbol: "MMMM", write: { f, c in c.monthSymbols[(f.month ?? 1) - 1] }, pattern: { names($0.monthSymbols) },
              read: { t, f, c in f.month = index(of: t, in: c.monthSymbols) }),
        Token(symbol: "dddd", write: { f, c in c.weekdaySymbols[(f.weekday ?? 1) - 1] }, pattern: { names($0.weekdaySymbols) }, read: ignore),
        Token(symbol: "MMM", write: { f, c in c.shortMonthSymbols[(f.month ?? 1) - 1] }, pattern: { names($0.shortMonthSymbols) },
              read: { t, f, c in f.month = index(of: t, in: c.shortMonthSymbols) }),
        Token(symbol: "ddd", write: { f, c in c.shortWeekdaySymbols[(f.weekday ?? 1) - 1] }, pattern: { names($0.shortWeekdaySymbols) }, read: ignore),
        Token(symbol: "YY", write: { f, _ in number((f.year ?? 0) % 100, digits: 2) }, pattern: { _ in #"\d{2}"# },
              read: { t, f, _ in f.year = Int(t).map { 2000 + $0 } }),
        Token(symbol: "MM", write: { f, _ in number(f.month, digits: 2) }, pattern: { _ in #"\d{2}"# }, read: { t, f, _ in f.month = Int(t) }),
        Token(symbol: "Do", write: { f, _ in ordinal(f.day ?? 1) }, pattern: { _ in #"\d{1,2}(?:st|nd|rd|th)"# },
              read: { t, f, _ in f.day = Int(t.prefix { $0.isNumber }) }),
        Token(symbol: "DD", write: { f, _ in number(f.day, digits: 2) }, pattern: { _ in #"\d{2}"# }, read: { t, f, _ in f.day = Int(t) }),
        Token(symbol: "HH", write: { f, _ in number(f.hour, digits: 2) }, pattern: { _ in #"\d{2}"# }, read: { t, f, _ in f.hour = Int(t) }),
        Token(symbol: "mm", write: { f, _ in number(f.minute, digits: 2) }, pattern: { _ in #"\d{2}"# }, read: { t, f, _ in f.minute = Int(t) }),
        Token(symbol: "ss", write: { f, _ in number(f.second, digits: 2) }, pattern: { _ in #"\d{2}"# }, read: { t, f, _ in f.second = Int(t) }),
        Token(symbol: "M", write: { f, _ in String(f.month ?? 1) }, pattern: { _ in #"\d{1,2}"# }, read: { t, f, _ in f.month = Int(t) }),
        Token(symbol: "D", write: { f, _ in String(f.day ?? 1) }, pattern: { _ in #"\d{1,2}"# }, read: { t, f, _ in f.day = Int(t) }),
    ]
}
