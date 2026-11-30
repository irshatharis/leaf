#if os(macOS)
import AppKit

/// The `leaf` command that comes inside the app (Config/leaf-command.sh), and the link to it that Install Command Line
/// Tool puts in /usr/local/bin. That folder is in every shell's PATH on a Mac (/etc/paths), as ~/.local/bin and
/// /opt/homebrew/bin aren't, and is writable only by an administrator on most Macs, who is asked for their password
/// as VS Code and BBEdit ask for it.
struct CommandLineTool {
    /// What is at the link's place.
    enum Status: Equatable {
        /// A link to this app's command.
        case installed
        /// Nothing, or a link to the command in another copy of Leaf, which the link to this one replaces.
        case free
        /// Something else called `leaf`, which is replaced only if you say so.
        case taken
    }

    let command: URL
    let link: URL

    var folder: URL { link.deletingLastPathComponent() }

    /// In the app's Helpers folder, apart from its Contents/MacOS, where "leaf" and "Leaf" would be one file on a disk
    /// that ignores case. The App Store build has none.
    static let bundled = CommandLineTool(
        command: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/leaf"),
        link: installFolder.appendingPathComponent("leaf")
    )

    private static var installFolder: URL {
        #if DEBUG
        // `-NotebookCommandLineToolFolder <path>`: another folder, to try installing without touching /usr/local/bin.
        if let path = UserDefaults.standard.string(forKey: "NotebookCommandLineToolFolder") {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        #endif
        return URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
    }

    var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: command.path) }

    var status: Status {
        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else {
            return (try? FileManager.default.attributesOfItem(atPath: link.path)) == nil ? .free : .taken
        }
        let target = URL(fileURLWithPath: destination, relativeTo: folder).standardizedFileURL
        if target.resolvingSymlinksInPath().path == command.resolvingSymlinksInPath().path { return .installed }
        return target.path.hasSuffix(".app/Contents/Helpers/leaf") ? .free : .taken
    }

    /// Puts the link in place, replacing what is there. False when the folder is an administrator's to change.
    func makeLink() throws -> Bool {
        let files = FileManager.default
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? files.attributesOfItem(atPath: link.path)) != nil { try files.removeItem(at: link) }
            try files.createSymbolicLink(at: link, withDestinationURL: command)
            return true
        } catch CocoaError.fileWriteNoPermission {
            return false
        }
    }

    /// The same, as an administrator, who the system asks for their password. False when they cancel.
    @MainActor
    func makeLinkAsAdministrator() throws -> Bool {
        let shell = "/bin/mkdir -p \(quoted(folder.path)) && /bin/ln -sfh \(quoted(command.path)) \(quoted(link.path))"
        let prompt = "Leaf wants to install the leaf command in \(folder.path)."
        let source = "do shell script \(appleScriptString(shell)) with prompt \(appleScriptString(prompt)) with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return true }
        if error[NSAppleScript.errorNumber] as? Int == userCanceledErr { return false }
        throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: error[NSAppleScript.errorMessage] as? String ?? "\(error)"])
    }

    private func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func appleScriptString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Install Command Line Tool…, in the app menu and ⌘K.
    @MainActor
    static func install() {
        let tool = bundled
        switch tool.status {
        case .installed:
            tell("The leaf command is already installed", "It is at \(tool.link.path). Type “leaf --help” in Terminal to see what it does.")
            return
        case .taken:
            let alert = NSAlert()
            alert.messageText = "Replace the “leaf” in \(tool.folder.path)?"
            alert.informativeText = "\(tool.link.path) is not Leaf’s command. Replacing it makes “leaf” in Terminal open Leaf."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        case .free:
            break
        }
        do {
            guard try tool.makeLink() || tool.makeLinkAsAdministrator() else { return }
            tell("The leaf command is installed", "Type “leaf” and a note or a folder in Terminal to open it in Leaf. “leaf --help” says more.")
        } catch {
            tell("The leaf command couldn’t be installed", error.localizedDescription, style: .warning)
        }
    }

    @MainActor
    private static func tell(_ message: String, _ information: String, style: NSAlert.Style = .informational) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = message
        alert.informativeText = information
        alert.runModal()
    }
}
#endif
