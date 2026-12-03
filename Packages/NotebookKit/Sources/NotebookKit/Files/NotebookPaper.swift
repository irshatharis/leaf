import PDFKit

/// The paper of a handwritten note's pages, as Notebook on the iPad made them: lines, squares or dots drawn into the
/// page itself. A hidden annotation on the page says which paper it is (`/NotebookPaper`); without it the page looks
/// the same, and is simply a page.
public enum PaperStyle: String, CaseIterable, Identifiable, Sendable {
    case blank, lined, squared, dotted, cornell

    public var id: String { rawValue }
}

enum NotebookPaper {
    /// The key of the hidden annotation that says which paper a page is.
    static let key = PDFAnnotationKey(rawValue: "/NotebookPaper")

    /// The paper Notebook made the page with, if it did.
    static func style(of page: PDFPage) -> PaperStyle? {
        for annotation in page.annotations {
            if let value = annotation.value(forAnnotationKey: key) as? String { return PaperStyle(rawValue: value) }
        }
        return nil
    }
}
