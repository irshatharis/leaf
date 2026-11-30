// Drives one Leaf process for screenshots, by its pid only, never the app in front.
// Usage: drive window <pid>                 prints the id of its largest on-screen window
//        drive key <pid> <keycode> [mods]   mods: any of cmd,shift,opt,ctrl joined by commas
//        drive type <pid> <text>
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3, let pid = Int32(args[2]) else {
    FileHandle.standardError.write(Data("usage: drive window|key|type <pid> ...\n".utf8))
    exit(2)
}

func post(_ code: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = flags
        if let text {
            let units = Array(text.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        event.postToPid(pid)
        usleep(12_000)
    }
}

switch args[1] {
case "window":
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let windows = list.filter {
        ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
    }
    func area(_ window: [String: Any]) -> Double {
        let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
    }
    guard let largest = windows.max(by: { area($0) < area($1) }) else { exit(1) }
    print(largest[kCGWindowNumber as String]!)
case "key":
    let names: [String: CGEventFlags] = ["cmd": .maskCommand, "shift": .maskShift, "opt": .maskAlternate, "ctrl": .maskControl]
    let flags = (args.count > 4 ? args[4] : "").split(separator: ",").reduce(into: CGEventFlags()) { $0.insert(names[String($1)]!) }
    post(CGKeyCode(args[3])!, flags)
case "type":
    for character in args[3] { post(0, text: String(character)) }
default:
    exit(2)
}
