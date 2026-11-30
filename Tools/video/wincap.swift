// wincap: records windows with ScreenCaptureKit while it plays a timed list of input events to their apps, so what is
// typed and what is recorded share one clock. Windows only, never the screen: other apps and the desktop can't appear.
// Usage: wincap <take.json>   (written by Tools/video/film.py; see Take below)
import AppKit
import AVFoundation
import ScreenCaptureKit

struct Take: Decodable {
    struct Window: Decodable {
        var name: String
        var pid: Int32?
        var bundle: String?
        var title: String?
    }
    struct Event: Decodable {
        var t: Double
        var kind: String
        var to: String?
        var text: String?
        var combo: String?
        var rect: [Double]?
        var cmd: [String]?
        var cwd: String?
        var out: String?
    }
    var out: String
    var duration: Double
    var fps: Int
    var windows: [Window]
    var prep: [Event]
    var events: [Event]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("wincap: \(message)\n".utf8))
    exit(1)
}

let take = try! JSONDecoder().decode(Take.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let outDir = URL(fileURLWithPath: take.out, isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func hostNow() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

func pid(of window: Take.Window) -> Int32? {
    if let pid = window.pid { return pid }
    return NSRunningApplication.runningApplications(withBundleIdentifier: window.bundle ?? "").first?.processIdentifier
}

// MARK: - Input

let keyCodes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
    "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
    "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39,
    "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50,
    "delete": 51, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126,
]
let shifted: [Character: String] = ["!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8",
                                    "(": "9", ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", ":": ";", "\"": "'",
                                    "<": ",", ">": ".", "?": "/", "~": "`", "|": "\\"]

/// Its own key state, so a key the owner holds down never mixes into an event posted here.
let source = CGEventSource(stateID: .privateState)

func post(_ code: CGKeyCode, flags: CGEventFlags, text: String?, to pid: Int32) {
    for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
        event.flags = flags
        if let text {
            let units = Array(text.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        event.postToPid(pid)
        if down { usleep(12_000) }
    }
}

func type(_ character: Character, to pid: Int32) {
    if character == "\n" { return post(36, flags: [], text: "\r", to: pid) }
    let lower = String(character).lowercased()
    if character == " " { return post(49, flags: [], text: " ", to: pid) }
    if let base = shifted[character], let code = keyCodes[base] { return post(code, flags: .maskShift, text: String(character), to: pid) }
    let code = keyCodes[lower] ?? 0
    post(code, flags: character.isUppercase ? .maskShift : [], text: String(character), to: pid)
}

func press(_ combo: String, to pid: Int32) {
    var flags: CGEventFlags = []
    var key = ""
    for part in combo.split(separator: "+").map(String.init) {
        switch part {
        case "cmd": flags.insert(.maskCommand)
        case "shift": flags.insert(.maskShift)
        case "opt": flags.insert(.maskAlternate)
        case "ctrl": flags.insert(.maskControl)
        default: key = part
        }
    }
    guard let code = keyCodes[key] else { fail("no key \(key) in \(combo)") }
    // No text of its own: a shortcut matched by the text it types never reaches the menu.
    post(code, flags: flags, text: nil, to: pid)
}

func axWindow(of pid: Int32) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    var value: AnyObject?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
          let windows = value as? [AXUIElement] else { return nil }
    return windows.first
}

func setFrame(_ rect: [Double], of pid: Int32) {
    guard let window = axWindow(of: pid) else { fail("no window of \(pid) to place") }
    var origin = CGPoint(x: rect[0], y: rect[1])
    var size = CGSize(width: rect[2], height: rect[3])
    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
}

func windowID(of pid: Int32) -> CGWindowID? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
        .max { area($0) < area($1) }
        .flatMap { $0[kCGWindowNumber as String] as? CGWindowID }
}

func area(_ info: [String: Any]) -> Double {
    let bounds = info[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
}

func onMain(_ work: () -> Void) {
    if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
}

func run(_ event: Take.Event, waits: Bool) {
    let target = event.to.flatMap { name in take.windows.first { $0.name == name } }
    let targetPid = target.flatMap(pid(of:))
    switch event.kind {
    case "type":
        guard let targetPid else { fail("type needs a running target") }
        for character in event.text ?? "" { type(character, to: targetPid) }
    case "key":
        guard let targetPid else { fail("key needs a running target") }
        press(event.combo ?? "", to: targetPid)
    case "activate":
        guard let targetPid else { fail("activate needs a running target") }
        // A background tool may not activate another app itself (cooperative activation); an Apple Event to the
        // bundle may, and only this build has its bundle identifier.
        guard let bundle = NSRunningApplication(processIdentifier: targetPid)?.bundleIdentifier else { fail("no bundle for \(targetPid)") }
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        script.arguments = ["-e", "tell application id \"\(bundle)\" to activate"]
        try! script.run()
        script.waitUntilExit()
    case "frame":
        guard let targetPid else { fail("frame needs a running target") }
        onMain { setFrame(event.rect ?? [], of: targetPid) }
    case "run":
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = event.cmd ?? []
        if let cwd = event.cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if let out = event.out {
            FileManager.default.createFile(atPath: out, contents: nil)
            process.standardOutput = FileHandle(forWritingAtPath: out)
            process.standardError = process.standardOutput
        }
        try! process.run()
        if waits { process.waitUntilExit() }
    case "still":
        // The window as it is, with its own traffic lights: a capture stream draws a sharing badge over them.
        guard let targetPid, let id = windowID(of: targetPid), let out = event.out else { fail("still needs a window") }
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l\(id)", out]
        try! shot.run()
        shot.waitUntilExit()
    default:
        fail("unknown event \(event.kind)")
    }
}

func play(_ events: [Take.Event], from start: Double, waits: Bool) {
    for event in events.sorted(by: { $0.t < $1.t }) {
        let delay = start + event.t - hostNow()
        if delay > 0 { usleep(useconds_t(delay * 1_000_000)) }
        run(event, waits: waits)
    }
}

// MARK: - Capture

/// One window's recording: frames as they change, timed from the take's start, with the frame before the start
/// written at zero so every file covers the whole take.
final class Recorder: NSObject, SCStreamOutput, @unchecked Sendable {
    let name: String
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let lock = NSLock()
    var start: Double?
    var held: CVPixelBuffer?
    var last: (buffer: CVPixelBuffer, time: Double)?
    var firstFrame: Double?
    var frames = 0

    init(name: String, url: URL, width: Int, height: Int, fps: Int) {
        self.name = name
        try? FileManager.default.removeItem(at: url)
        writer = try! AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 40_000_000, AVVideoExpectedSourceFrameRateKey: fps],
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let infos = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = infos.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let time = sample.presentationTimeStamp.seconds
        lock.lock()
        defer { lock.unlock() }
        if firstFrame == nil { firstFrame = time }
        guard let start else { held = buffer; return }
        append(buffer, at: max(0, time - start))
    }

    /// Called once with the take's start: the frame shown then is the file's first.
    func begin(at start: Double) {
        lock.lock()
        defer { lock.unlock() }
        self.start = start
        if let held { append(held, at: 0) }
    }

    private func append(_ buffer: CVPixelBuffer, at time: Double) {
        if let last, time <= last.time { return }
        guard input.isReadyForMoreMediaData else { return }
        if adaptor.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 6000)) {
            last = (buffer, time)
            frames += 1
        }
    }

    func finish(at duration: Double) async {
        lock.withLock {
            if let last, duration > last.time + 0.001 { append(last.buffer, at: duration) }
            input.markAsFinished()
        }
        await writer.finishWriting()
    }
}

struct Report: Encodable {
    struct Window: Encodable {
        var name: String
        var file: String
        var frame: [Double]
        var pixels: [Int]
        var frames: Int
    }
    var duration: Double
    var startLag: Double
    var windows: [Window]
    var late: Double
}

@MainActor
func main() async {
    NSApplication.shared.setActivationPolicy(.prohibited)
    play(take.prep, from: hostNow(), waits: true)

    let content = try! await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    var streams: [(SCStream, Recorder, SCWindow)] = []
    for spec in take.windows {
        guard let pid = pid(of: spec) else { fail("\(spec.name) is not running") }
        let candidates = content.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 100 && $0.isOnScreen
                && (spec.title == nil || ($0.title ?? "").contains(spec.title!))
        }
        guard let window = candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
            fail("no window for \(spec.name) (pid \(pid), title \(spec.title ?? "any"))")
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = Double(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(take.fps))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.queueDepth = 8
        let recorder = Recorder(name: spec.name, url: outDir.appendingPathComponent("\(spec.name).mov"),
                                width: config.width, height: config.height, fps: take.fps)
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try! stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: DispatchQueue(label: spec.name))
        streams.append((stream, recorder, window))
    }
    let asked = hostNow()
    for (stream, _, _) in streams { try! await stream.startCapture() }
    while streams.contains(where: { entry in entry.1.lock.withLock { entry.1.firstFrame == nil } }) {
        try? await Task.sleep(for: .milliseconds(5))
        if hostNow() - asked > 3 { fail("no frames within 3 s") }
    }
    let start = hostNow()
    for (_, recorder, _) in streams { recorder.begin(at: start) }

    let events = take.events
    let late = await Task.detached { () -> Double in
        play(events, from: start, waits: false)
        let end = start + take.duration
        let wait = end - hostNow()
        if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
        return max(0, hostNow() - end)
    }.value

    for (stream, recorder, _) in streams {
        try? await stream.stopCapture()
        await recorder.finish(at: take.duration)
    }
    let report = Report(duration: take.duration, startLag: start - asked, windows: streams.map { _, recorder, window in
        Report.Window(name: recorder.name, file: "\(recorder.name).mov",
                      frame: [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height],
                      pixels: [Int(recorder.input.outputSettings?[AVVideoWidthKey] as? Int ?? 0), Int(recorder.input.outputSettings?[AVVideoHeightKey] as? Int ?? 0)],
                      frames: recorder.frames)
    }, late: late)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try! encoder.encode(report).write(to: outDir.appendingPathComponent("report.json"))
    print("recorded \(streams.map { "\($0.1.name) \($0.1.frames) frames" }.joined(separator: ", ")) in \(outDir.path)")
}

await main()
