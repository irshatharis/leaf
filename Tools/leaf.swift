// leaf: opens notes and folders in Leaf's window from the terminal. Built into Leaf.app as Contents/Helpers/leaf
// (Config/leaf-command.sh), which Install Command Line Tool links to from /usr/local/bin.
import AppKit

let usage = """
Usage: leaf [-n] [path ...]

Opens notes and folders in Leaf's window, and returns at once.

  leaf                 bring Leaf to the front, opening it if needed
  leaf note.md ...     open notes; a missing .md, .markdown, .adoc or .txt file is created first
  leaf folder          add the folder to the sidebar, or show it there
  leaf -n note.md ...  open each note in a window of its own instead

Options:
  -n, --new-window     open the notes in windows of their own, beside Leaf's window;
                       a note that has one already comes to the front
  -h, --help           show this help
  -v, --version        show the version of Leaf the command opens
  --                   treat what follows as paths, even if it starts with -

Environment:
  LEAF_APP             the Leaf.app to open (default: the one this command is in,
                       else /Applications/Leaf.app)
  LEAF_APP_ARGS        arguments for Leaf when the command starts it, such as
                       "-NotebookLibrary ~/test-notes" to try a build on other notes
"""

let noteExtensions: Set<String> = ["md", "markdown", "adoc", "asciidoc", "txt", "text"]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("leaf: \(message)\n".utf8))
    exit(1)
}

func expandingTilde(_ path: String) -> String {
    (path as NSString).expandingTildeInPath
}

/// What a path on the command line is to Leaf.
enum Target {
    case folder(URL)
    case note(URL)
    case newNote(URL)

    var url: URL {
        switch self {
        case .folder(let url), .note(let url), .newNote(let url): url
        }
    }
}

/// Leaf knows its folders by their real paths, so a note reached through a symlink (`~/vaults/x` pointing into
/// iCloud Drive) must name the real path too. A new note's missing folders are kept as typed.
func resolvingSymlinks(_ url: URL) -> URL {
    var existing = url
    var rest: [String] = []
    while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
        rest.insert(existing.lastPathComponent, at: 0)
        existing.deleteLastPathComponent()
    }
    let real = realpath(existing.path, nil).map { pointer in
        defer { free(pointer) }
        return URL(fileURLWithPath: String(cString: pointer))
    } ?? existing
    return rest.reduce(real) { $0.appendingPathComponent($1) }
}

func target(for argument: String) -> Target {
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let url = resolvingSymlinks(URL(fileURLWithPath: expandingTilde(argument), relativeTo: cwd).standardizedFileURL)
    let isNote = noteExtensions.contains(url.pathExtension.lowercased())
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        guard isNote else { fail("\(argument): no such file or folder (give it a .md extension to create a note)") }
        return .newNote(url)
    }
    if isDirectory.boolValue { return .folder(url) }
    guard isNote else { fail("\(argument): not a note (Leaf opens .md, .markdown, .adoc and .txt files, and folders)") }
    return .note(url)
}

func create(_ url: URL) {
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: Data()) else { throw CocoaError(.fileWriteUnknown) }
    } catch {
        fail("can't create \(url.path): \(error.localizedDescription)")
    }
}

/// The instance of this very bundle that is running, not another copy with the same bundle identifier (a build next to
/// the installed app, say), which Launch Services could pick instead.
func running(_ app: URL, bundleID: String) -> NSRunningApplication? {
    let path = app.resolvingSymlinksInPath().path
    return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
        !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
    }
}

/// Leaf's own parameter of Open Documents: its notes open in windows of their own ('LNwn',
/// `NotebookAppDelegate.newWindowsKeyword`).
let newWindowsKeyword = AEKeyword(0x4C4E_776E)

/// An Open Documents event for `urls`, or Reopen when there is nothing to open, to `target`. With `newWindows` the
/// notes open in windows of their own: a parameter of the event, so it goes with it to the very Leaf it is sent to.
func openEvent(_ urls: [URL], newWindows: Bool, to target: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
    let id = urls.isEmpty ? AEEventID(kAEReopenApplication) : AEEventID(kAEOpenDocuments)
    let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: id, targetDescriptor: target,
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    if !urls.isEmpty {
        let list = NSAppleEventDescriptor.list()
        for (index, url) in urls.enumerated() { list.insert(NSAppleEventDescriptor(fileURL: url), at: index + 1) }
        event.setParam(list, forKeyword: keyDirectObject)
    }
    if newWindows { event.setParam(NSAppleEventDescriptor(boolean: true), forKeyword: newWindowsKeyword) }
    return event
}

/// Sends the event to that process alone.
func send(_ urls: [URL], newWindows: Bool, to pid: pid_t) -> Bool {
    let event = openEvent(urls, newWindows: newWindows, to: NSAppleEventDescriptor(processIdentifier: pid))
    return (try? event.sendEvent(options: [.noReply], timeout: 5)) != nil
}

func launch(_ app: URL, opening urls: [URL], newWindows: Bool) {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.arguments = (ProcessInfo.processInfo.environment["LEAF_APP_ARGS"] ?? "")
        .split(whereSeparator: \.isWhitespace).map { expandingTilde(String($0)) }
    let done = DispatchSemaphore(value: 0)
    var failure: Error?
    let finish: (NSRunningApplication?, Error?) -> Void = { _, error in
        failure = error
        done.signal()
    }
    if newWindows {
        // Started with the event itself, as Leaf is with the files it is started to open.
        configuration.appleEvent = openEvent(urls, newWindows: true, to: nil)
        NSWorkspace.shared.openApplication(at: app, configuration: configuration, completionHandler: finish)
    } else if urls.isEmpty {
        NSWorkspace.shared.openApplication(at: app, configuration: configuration, completionHandler: finish)
    } else {
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: configuration, completionHandler: finish)
    }
    done.wait()
    if let failure { fail("can't open \(app.path): \(failure.localizedDescription)") }
}

var arguments = Array(CommandLine.arguments.dropFirst())
var paths: [String] = []
var showsVersion = false
var newWindows = false
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "-h", "--help":
        print(usage)
        exit(0)
    case "--":
        paths += arguments
        arguments = []
    case "-v", "--version":
        showsVersion = true
    case "-n", "--new-window":
        newWindows = true
    case _ where argument.hasPrefix("-"):
        fail("unknown option \(argument) (see leaf --help)")
    default:
        paths.append(argument)
    }
}

if newWindows {
    if paths.isEmpty { fail("-n opens notes in windows of their own: name a note (see leaf --help)") }
    for case .folder(let url) in paths.map(target(for:)) { fail("\(url.path): a folder opens in Leaf's window, not one of its own (leave out -n)") }
}

/// The Leaf.app this command is in, through the link to it that Install Command Line Tool made; a copy of the command
/// on its own opens the one in Applications.
func containingApp() -> URL {
    guard let helpers = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent(),
          helpers.path.hasSuffix(".app/Contents/Helpers") else { return URL(fileURLWithPath: "/Applications/Leaf.app") }
    return helpers.deletingLastPathComponent().deletingLastPathComponent()
}

let app = (ProcessInfo.processInfo.environment["LEAF_APP"].map { URL(fileURLWithPath: expandingTilde($0)) } ?? containingApp()).standardizedFileURL
guard let bundle = Bundle(url: app), let bundleID = bundle.bundleIdentifier else {
    fail("no Leaf at \(app.path) (set LEAF_APP to where Leaf is)")
}

if showsVersion {
    let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    let build = bundle.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    print("leaf \(version) (\(build)), \(app.path)")
    exit(0)
}

let targets = paths.map(target(for:))
for case .newNote(let url) in targets { create(url) }
let urls = targets.map(\.url)

if let instance = running(app, bundleID: bundleID), send(urls, newWindows: newWindows, to: instance.processIdentifier) {
    instance.activate()
} else {
    launch(app, opening: urls, newWindows: newWindows)
}
