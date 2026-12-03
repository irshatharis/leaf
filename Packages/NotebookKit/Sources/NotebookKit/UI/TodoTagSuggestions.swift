#if os(macOS)
import AppKit
import SwiftUI

/// A `#tag` typed in a to-do's words in To-dos: the tags there are, offered in the popup a note offers them in.
@MainActor
final class TodoTagSuggestions {
    private let panel = LinkSuggestionPanel()
    /// Where the name being typed starts, after its `#`.
    private var anchor: Int?
    /// Where the one closed with Escape or picked starts: the popup stays closed while it is typed.
    private var dismissed: Int?

    /// The words changed: the popup follows the tag being typed before the caret, if any.
    func update(_ editing: TodoEditing) {
        guard let field = NSApp.keyWindow?.firstResponder as? NSTextView, field.isFieldEditor, field.string == editing.title,
              field.selectedRange().length == 0,
              let typing = NoteTags.typing(in: editing.title as NSString, caret: field.selectedRange().location, lineStart: 0) else {
            dismissed = nil
            return close()
        }
        guard typing.anchor != dismissed, let window = field.window else { return close() }
        dismissed = nil
        anchor = typing.anchor
        let caret = field.firstRect(forCharacterRange: NSRange(location: typing.anchor - 1, length: 0), actualRange: nil)
        panel.onPick = { [weak self, weak editing] suggestion in
            if let editing { self?.pick(suggestion, in: editing) }
        }
        panel.show(editing.workspace.tagSuggestions(typing.query), query: typing.query, at: caret, in: window)
    }

    /// ↑, ↓, Return, Tab and Escape while the popup shows; nil for the field's own.
    func key(_ press: KeyPress, in editing: TodoEditing) -> KeyPress.Result? {
        guard panel.isVisible else { return nil }
        switch press.key {
        case .upArrow: panel.move(by: -1)
        case .downArrow: panel.move(by: 1)
        case .return, .tab:
            if let suggestion = panel.selected { pick(suggestion, in: editing) } else { close() }
        case .escape:
            dismissed = anchor
            close()
        default:
            return nil
        }
        return .handled
    }

    func close() {
        anchor = nil
        panel.close()
    }

    private func pick(_ suggestion: LinkSuggestion, in editing: TodoEditing) {
        guard let anchor else { return close() }
        close()
        dismissed = anchor
        editing.pickTag(suggestion.insert, at: anchor)
    }
}
#endif
