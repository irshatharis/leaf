import Foundation
import Testing
@testable import NotebookKit

/// Tags as Obsidian writes them, `#name`, in to-dos and anywhere in a note.
@Suite("Tags")
struct NoteTagsTests {
    private func tags(_ markdown: String) -> [String] {
        NoteTags.all(in: MarkdownParser.parse(markdown)).map(\.name)
    }

    private func todo(_ line: String) -> Todo? {
        Todos.open(in: line).first
    }

    @Test func aToDoHasItsTagsApartFromItsWords() throws {
        let todo = try #require(todo("- [ ] renew passport #personal #Admin 📅 2026-12-01"))
        #expect(todo.tags.map(\.name) == ["personal", "Admin"])
        #expect(todo.text == "renew passport")
        #expect(todo.due == TodoDue(year: 2026, month: 12, day: 1))
        #expect(self.todo("- [ ] #errands buy milk")?.text == "buy milk")
    }

    @Test func tagsAreLettersDigitsAndTheirMarks() {
        #expect(tags("#work/meetings and #to_do-list #café #1st") == ["work/meetings", "to_do-list", "café", "1st"])
        #expect(tags("#tag. and #tag,") == ["tag"], "punctuation ends a tag, and a tag counts once")
        #expect(tags("## Plan #work") == ["work"], "a tag in a heading")
        #expect(tags("#Personal and #personal") == ["Personal"], "one tag whatever its case")
    }

    @Test func whatIsNoTag() {
        #expect(tags("# Title\n## Section\n###### Deep") == [], "headings")
        #expect(tags("`#code` and ``a #b``") == [], "code spans")
        #expect(tags("```\n#inside a block\n```") == [], "code blocks")
        #expect(tags("https://x.com/#a and <https://x.com/#b>") == [], "addresses")
        #expect(tags("[[note#heading]] and ![[note#part]]") == [], "links to a heading")
        #expect(tags("[words](other.md#heading)") == [], "a link's address")
        #expect(tags("a#b and C#") == [], "inside a word")
        #expect(tags("#2024 and #12") == [], "only digits")
        #expect(tags("\\#escaped") == [], "escaped")
        #expect(tags("# ") == [], "a # alone")
    }

    @Test func aNoteMayHaveTagsOnlyWithAHashBeforeAName() {
        #expect(NoteTags.mayHave("text #tag"))
        #expect(NoteTags.mayHave("#tag at the start"))
        #expect(NoteTags.mayHave("line\n#tag"))
        #expect(!NoteTags.mayHave("# Heading\n\n## Another\n"))
        #expect(!NoteTags.mayHave("a#b and https://x.com/#a"))
    }

    @Test func aNameTypedForANewTag() {
        #expect(NoteTags.name(from: " #Big Trip ") == "Big-Trip")
        #expect(NoteTags.name(from: "work/meetings") == "work/meetings")
        #expect(NoteTags.name(from: "a.b!") == "ab")
        #expect(NoteTags.name(from: "2024") == nil)
        #expect(NoteTags.name(from: "  ") == nil)
    }

    // MARK: Typing

    private func typing(_ marked: String) -> String? {
        let caret = (marked as NSString).range(of: "|").location
        let text = marked.replacingOccurrences(of: "|", with: "") as NSString
        let lineStart = text.lineRange(for: NSRange(location: caret, length: 0)).location
        return NoteTags.typing(in: text, caret: caret, lineStart: lineStart)?.query
    }

    @Test func aTagIsTypedFromAHashAndALetter() {
        #expect(typing("buy milk #p|") == "p")
        #expect(typing("#pers|") == "pers", "at the start of a line")
        #expect(typing("- [ ] call #work/me|") == "work/me")
        #expect(typing("one\n#tw|") == "tw")
        #expect(typing("#|") == nil, "nothing typed yet")
        #expect(typing("# |") == nil, "a heading")
        #expect(typing("## H|") == nil, "a heading's words")
        #expect(typing("##H|") == nil)
        #expect(typing("#1|") == nil, "a number")
        #expect(typing("a#b|") == nil, "inside a word")
        #expect(typing("#tag done |") == nil, "a space ends it")
    }

    // MARK: Writing

    private func changed(_ source: String, adding: String? = nil, removing: [String] = []) -> String {
        let document = MarkdownParser.parse(source)
        let text = source as NSString
        guard let change = NoteTags.change(in: text, line: document.lines[0], adding: adding.map(NoteTag.init), removing: removing.map(NoteTag.init)) else {
            return source
        }
        return text.replacingCharacters(in: change.range, with: change.replacement)
    }

    @Test func aTagGoesAfterTheWordsBeforeTheDate() {
        #expect(changed("- [ ] renew passport", adding: "personal") == "- [ ] renew passport #personal")
        #expect(changed("- [ ] renew passport 📅 2026-12-01", adding: "personal") == "- [ ] renew passport #personal 📅 2026-12-01")
        #expect(changed("- [ ] call #work", adding: "Sintj") == "- [ ] call #work #Sintj")
        #expect(changed("- [ ] note it ^abc123", adding: "x") == "- [ ] note it #x ^abc123")
        #expect(changed("- [ ] ", adding: "x") == "- [ ] #x")
        #expect(changed("- [ ] call #Personal", adding: "personal") == "- [ ] call #Personal", "already there")
    }

    @Test func aTagTakenAwayGoesWithItsSpace() {
        #expect(changed("- [ ] renew passport #personal", removing: ["Personal"]) == "- [ ] renew passport")
        #expect(changed("- [ ] #personal renew", removing: ["personal"]) == "- [ ] renew")
        #expect(changed("- [ ] a #x b #y 📅 2026-12-01", removing: ["x", "y"]) == "- [ ] a b 📅 2026-12-01")
    }

    @Test func aTagSwappedForAnotherStaysWhereItWas() {
        #expect(changed("- [ ] call #work today", adding: "sintj", removing: ["work"]) == "- [ ] call #sintj today")
        #expect(changed("- [ ] call #work #sintj", adding: "sintj", removing: ["work"]) == "- [ ] call #sintj", "the other was already there")
    }

    @Test func aTagIsRenamedWhereverItIsWritten() throws {
        let note = """
        # Plan #Work

        - [ ] call Anna #work
        - [ ] book #work/travel and `#work` in code
        Some words about #workshop and #WORK.
        """
        let renamed = try #require(NoteTags.renaming(NoteTag("work"), to: "Sintj", in: note))
        #expect(renamed.text == """
        # Plan #Sintj

        - [ ] call Anna #Sintj
        - [ ] book #Sintj/travel and `#work` in code
        Some words about #workshop and #Sintj.
        """)
        #expect(renamed.renamed == [0: "Work", 1: "work", 2: "work/travel", 3: "WORK"])
        #expect(NoteTags.renaming(NoteTag("errands"), to: "x", in: note) == nil)
    }

    @Test func renamingBackTakesOnlyWhatWasRenamed() throws {
        let note = "- [ ] a #sintj\n- [ ] b #work\n- [ ] c #sintj\n"
        let renamed = try #require(NoteTags.renaming(NoteTag("work"), to: "sintj", in: note))
        #expect(renamed.text == "- [ ] a #sintj\n- [ ] b #sintj\n- [ ] c #sintj\n")
        #expect(renamed.renamed == [1: "work"])
        let back = try #require(NoteTags.renaming(NoteTag("sintj"), to: "work", in: renamed.text, only: renamed.renamed))
        #expect(back.text == note)
        #expect(back.renamed == [0: "sintj"])
    }
}
