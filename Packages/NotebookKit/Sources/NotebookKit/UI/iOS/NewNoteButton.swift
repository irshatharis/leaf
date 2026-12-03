#if os(iOS)
import SwiftUI

/// New Note in a toolbar, in glass of the accent colour as Done is, so that it stands out from the other buttons.
struct NewNoteButton: View {
    let workspace: Workspace
    /// Where the note goes; none for the folder new notes go to.
    var folder: URL?

    var body: some View {
        Button { workspace.newNote(in: folder) } label: {
            Label("New Note", systemImage: "square.and.pencil")
        }
        .buttonStyle(.glassProminent)
        // Nowhere to put it: no folder is open in Notebook, only files kept on their own.
        .disabled(folder == nil && workspace.folderForNewNote == nil)
    }
}
#endif
