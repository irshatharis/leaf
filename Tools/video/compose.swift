// compose: draws the film's frames from build/video/work/plan.json and the recorded takes, and writes them to stdout
// as raw BGRA for ffmpeg. The recorded window sits on Leaf green with rounded corners and a shadow; a camera eases
// toward the action; the terminal and the end card are drawn here; captions sit at the bottom.
// Usage: compose <plan.json> | ffmpeg -f rawvideo -pix_fmt bgra -s WxH -r FPS -i - ...
import AppKit
import AVFoundation
import CoreText
import VideoToolbox

struct Plan: Decodable {
    struct Line: Decodable { var t: Double; var dur: Double; var caption: String }
    struct Camera: Decodable { var t: Double; var zoom: Double?; var at: [Double]?; var dur: Double? }
    struct Keystroke: Decodable { var t: Double; var text: String; var output: String? }
    struct Terminal: Decodable { var cwd: String; var rect: [Double]; var solo: Bool? }
    struct Card: Decodable { var title: String; var tagline: String; var url: String }
    struct Scene: Decodable {
        var id: String
        var start: Double
        var duration: Double
        var lines: [Line]
        var cameras: [Camera]
        var term: [Keystroke]
        var terminal: Terminal?
        var card: Card?
        var enter: Bool
        var take: String
        var records: Bool
    }
    var size: [Int]
    var fps: Int
    var duration: Double
    var icon: String
    var scenes: [Scene]
}

let plan = try! JSONDecoder().decode(Plan.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let W = CGFloat(plan.size[0]), H = CGFloat(plan.size[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func ease(_ x: Double) -> Double {
    let t = min(max(x, 0), 1)
    return t * t * t * (t * (t * 6 - 15) + 10)
}

func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }

func image(at path: String) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

func makeContext(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}

// MARK: - Recorded windows

/// A take's frames in order, read as time moves forward.
final class Footage {
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    var current: CGImage?
    var next: (time: Double, buffer: CMSampleBuffer)?

    init(_ url: URL) {
        let asset = AVURLAsset(url: url)
        let track = asset.tracks(withMediaType: .video)[0]
        reader = try! AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        advance()
    }

    private func advance() {
        next = output.copyNextSampleBuffer().map { ($0.presentationTimeStamp.seconds, $0) }
    }

    func frame(at time: Double) -> CGImage? {
        while let pending = next, pending.time <= time + 0.0001 {
            var made: CGImage?
            if let buffer = pending.buffer.imageBuffer { VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &made) }
            current = made ?? current
            advance()
        }
        return current
    }
}

/// What every recorded scene shares: the still the window was before capture, its corner radius, and the corner
/// with the traffic lights, which the capture stream covers with its sharing badge.
struct Window {
    let still: CGImage
    let radius: CGFloat
    let patch: CGRect
    let reference: CGPoint

    init(still: CGImage) {
        self.still = still
        var diagonal = 0
        let data = still.dataProvider!.data! as Data
        let row = still.bytesPerRow, bpp = still.bitsPerPixel / 8
        let alphaFirst = [.premultipliedFirst, .first, .noneSkipFirst].contains(still.alphaInfo)
        while diagonal < 200 {
            let offset = diagonal * row + diagonal * bpp + (alphaFirst ? 0 : 3)
            if data[offset] > 128 { break }
            diagonal += 1
        }
        // An in-app snapshot has square corners; macOS 27 draws a window's at 34 px of 2400.
        radius = diagonal > 0 ? CGFloat(diagonal) / (1 - 1 / sqrt(2)) : 34 * CGFloat(still.width) / 2400
        let scale = CGFloat(still.width) / 1200
        patch = CGRect(x: 8 * scale, y: 10 * scale, width: 86 * scale, height: 34 * scale)
        reference = CGPoint(x: 100 * scale, y: 27 * scale)
    }
}

func pixel(_ image: CGImage, _ point: CGPoint) -> [CGFloat] {
    let context = makeContext(1, 1)
    context.draw(image, in: CGRect(x: -point.x, y: point.y - CGFloat(image.height) + 1, width: CGFloat(image.width), height: CGFloat(image.height)))
    let p = context.data!.assumingMemoryBound(to: UInt8.self)
    return [CGFloat(p[2]), CGFloat(p[1]), CGFloat(p[0])]
}

/// The still's traffic lights, darkened as the live frame is darkened there (the ⌘K palette dims the window).
func trafficLights(_ window: Window, matching frame: CGImage) -> CGImage {
    let live = pixel(frame, window.reference), still = pixel(window.still, window.reference)
    let ratio = (0..<3).map { min(1.2, live[$0] / max(1, still[$0])) }
    let crop = window.still.cropping(to: window.patch)!
    let context = makeContext(crop.width, crop.height)
    context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
    let p = context.data!.assumingMemoryBound(to: UInt8.self)
    for index in 0..<(crop.width * crop.height) {
        for channel in 0..<3 {
            let i = index * 4 + (2 - channel)
            p[i] = UInt8(min(255, CGFloat(p[i]) * ratio[channel]))
        }
    }
    return context.makeImage()!
}

// MARK: - Layout and camera

/// Where the window sits on the canvas, in canvas pixels with the origin at the top left.
func windowRect(_ scene: Plan.Scene, aspect: CGFloat) -> CGRect {
    let height = H * (scene.terminal == nil ? 0.8 : 0.7)
    let width = height * aspect
    let center = scene.terminal == nil ? CGPoint(x: W / 2, y: H * 0.47) : CGPoint(x: W * 0.6, y: H * 0.45)
    return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
}

struct CameraState { var zoom: CGFloat = 1; var at = CGPoint(x: 0.5, y: 0.5) }

/// The camera at a time of the film: each key eases from wherever the camera was to where the key points.
func camera(at time: Double) -> CameraState {
    var state = CameraState()
    for scene in plan.scenes {
        for key in scene.cameras {
            let start = scene.start + key.t
            guard time > start else { return state }
            let target = CameraState(zoom: CGFloat(key.zoom ?? 1), at: key.at.map { CGPoint(x: $0[0], y: $0[1]) } ?? CGPoint(x: 0.5, y: 0.5))
            let t = ease((time - start) / (key.dur ?? 1.3))
            state = CameraState(zoom: lerp(state.zoom, target.zoom, t),
                                at: CGPoint(x: lerp(state.at.x, target.at.x, t), y: lerp(state.at.y, target.at.y, t)))
        }
    }
    return state
}

/// Canvas to screen for a camera looking at a point of the window.
func transform(_ camera: CameraState, window: CGRect) -> CGAffineTransform {
    let focus = CGPoint(x: window.minX + window.width * camera.at.x, y: window.minY + window.height * camera.at.y)
    let center = CGPoint(x: W / 2 + (focus.x - W / 2) * (1 - 1 / camera.zoom), y: H / 2 + (focus.y - H / 2) * (1 - 1 / camera.zoom))
    return CGAffineTransform(translationX: W / 2, y: H / 2).scaledBy(x: camera.zoom, y: camera.zoom).translatedBy(x: -center.x, y: -center.y)
}

// MARK: - Text

func attributed(_ text: String, size: CGFloat, weight: NSFont.Weight, color textColor: CGColor, mono: Bool = false) -> NSAttributedString {
    let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(cgColor: textColor)!])
}

/// Draws a line of text with its top left at a point of a top-left-origin context.
func draw(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
    let line = CTLineCreateWithAttributedString(text)
    var ascent: CGFloat = 0
    _ = CTLineGetTypographicBounds(line, &ascent, nil, nil)
    context.saveGState()
    context.textMatrix = .identity
    context.translateBy(x: point.x, y: point.y + ascent)
    context.scaleBy(x: 1, y: -1)
    context.textPosition = .zero
    CTLineDraw(line, context)
    context.restoreGState()
}

func width(of text: NSAttributedString) -> CGFloat {
    CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil))
}

func roundedRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: min(radius, rect.width / 2), cornerHeight: min(radius, rect.height / 2), transform: nil)
}

// MARK: - Pieces

let background: CGImage = {
    let context = makeContext(Int(W), Int(H))
    let gradient = CGGradient(colorsSpace: space, colors: [color(0x5CA957), color(0x28682E)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: H), end: CGPoint(x: W * 0.15, y: 0),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(glow, startCenter: CGPoint(x: W * 0.3, y: H * 0.85), startRadius: 0,
                               endCenter: CGPoint(x: W * 0.3, y: H * 0.85), endRadius: W * 0.6, options: [])
    return context.makeImage()!
}()

func drawWindow(_ frame: CGImage, window: Window, in rect: CGRect, context: CGContext, alpha: CGFloat) {
    let scale = rect.width / CGFloat(frame.width)
    let path = roundedRect(rect, window.radius * scale)
    context.saveGState()
    context.setAlpha(alpha)
    context.setShadow(offset: CGSize(width: 0, height: 24), blur: 70, color: color(0x0B2A10, 0.45))
    context.addPath(path)
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.setAlpha(alpha)
    context.addPath(path)
    context.clip()
    // CGContext draws images bottom-up; the canvas is top-down, so flip within the rect.
    func put(_ image: CGImage, _ target: CGRect) {
        context.saveGState()
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: target.size))
        context.restoreGState()
    }
    put(frame, rect)
    let patch = window.patch
    put(trafficLights(window, matching: frame), CGRect(x: rect.minX + patch.minX * scale, y: rect.minY + patch.minY * scale,
                                                       width: patch.width * scale, height: patch.height * scale))
    context.restoreGState()
}

/// The terminal at a time of the film: every command typed so far, with what it printed.
func drawTerminal(_ terminal: Plan.Terminal, time: Double, in context: CGContext) {
    let rect = CGRect(x: W * terminal.rect[0], y: H * terminal.rect[1], width: W * terminal.rect[2], height: H * terminal.rect[3])
    let path = roundedRect(rect, 18)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: 22), blur: 60, color: color(0x0B2A10, 0.5))
    context.addPath(path)
    context.setFillColor(color(0x1C1D1F))
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(path)
    context.clip()
    let bar: CGFloat = 52
    context.setFillColor(color(0x2A2B2E))
    context.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: bar))
    for (index, hex) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        context.setFillColor(color(UInt32(hex)))
        context.fillEllipse(in: CGRect(x: rect.minX + 22 + CGFloat(index) * 26, y: rect.minY + bar / 2 - 8, width: 16, height: 16))
    }
    let title = attributed("\(terminal.cwd) — zsh", size: 20, weight: .medium, color: color(0xFFFFFF, 0.55))
    draw(title, at: CGPoint(x: rect.midX - width(of: title) / 2, y: rect.minY + bar / 2 - 13), in: context)

    var lines: [String] = []
    var typing = ""
    let prompt = "\(terminal.cwd) % "
    for stroke in allKeystrokes where stroke.t <= time {
        if stroke.text == "\n" {
            lines.append(prompt + typing)
            typing = ""
            if let output = stroke.output, let text = try? String(contentsOfFile: output, encoding: .utf8), !text.isEmpty {
                lines += text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).dropLast(text.hasSuffix("\n") ? 1 : 0)
            }
        } else {
            typing += stroke.text
        }
    }
    let size: CGFloat = 25
    let lineHeight = size * 1.42
    let rows = Int((rect.height - bar - 36) / lineHeight)
    let shown = Array((lines + [prompt + typing]).suffix(rows))
    for (index, line) in shown.enumerated() {
        let y = rect.minY + bar + 18 + CGFloat(index) * lineHeight
        let isPrompt = line.hasPrefix(prompt)
        if isPrompt {
            let head = attributed(prompt, size: size, weight: .semibold, color: color(0x8FD88A))
            draw(head, at: CGPoint(x: rect.minX + 26, y: y), in: context)
            draw(attributed(String(line.dropFirst(prompt.count)), size: size, weight: .regular, color: color(0xF2F2F2), mono: true),
                 at: CGPoint(x: rect.minX + 26 + width(of: head), y: y), in: context)
        } else {
            draw(attributed(line, size: size, weight: .regular, color: color(0xD0D0D0), mono: true), at: CGPoint(x: rect.minX + 26, y: y), in: context)
        }
        if index == shown.count - 1, time.truncatingRemainder(dividingBy: 1.0) < 0.6 || !typing.isEmpty {
            let x = rect.minX + 26 + width(of: attributed(prompt, size: size, weight: .semibold, color: color(0))) +
                width(of: attributed(typing, size: size, weight: .regular, color: color(0), mono: true))
            context.setFillColor(color(0xF2F2F2, 0.85))
            context.fill(CGRect(x: x + 2, y: y + 3, width: size * 0.6, height: size * 1.2))
        }
    }
    context.restoreGState()
}

let allKeystrokes: [Plan.Keystroke] = plan.scenes.flatMap { scene in scene.term.map { Plan.Keystroke(t: scene.start + $0.t, text: $0.text, output: $0.output) } }
let icon = image(at: plan.icon)

func drawCard(_ card: Plan.Card, local: Double, in context: CGContext) {
    func appear(_ delay: Double) -> Double { ease((local - delay) / 0.7) }
    let iconSize: CGFloat = 300
    if let icon {
        let t = appear(0.1)
        let size = iconSize * lerp(0.9, 1, t)
        context.saveGState()
        context.setAlpha(CGFloat(t))
        context.setShadow(offset: CGSize(width: 0, height: 18), blur: 50, color: color(0x0B2A10, 0.45))
        context.translateBy(x: W / 2 - size / 2, y: H * 0.36 + size / 2)
        context.scaleBy(x: 1, y: -1)
        context.draw(icon, in: CGRect(x: 0, y: 0, width: size, height: size))
        context.restoreGState()
    }
    let texts: [(NSAttributedString, CGFloat, Double)] = [
        (attributed(card.title, size: 110, weight: .bold, color: color(0xFFFFFF)), H * 0.36 + iconSize / 2 + 40, 0.5),
        (attributed(card.tagline, size: 42, weight: .regular, color: color(0xFFFFFF, 0.9)), H * 0.36 + iconSize / 2 + 185, 0.8),
        (attributed(card.url, size: 40, weight: .semibold, color: color(0x1F5A26)), H * 0.36 + iconSize / 2 + 270, 1.1),
    ]
    for (index, (text, y, delay)) in texts.enumerated() {
        let t = appear(delay)
        context.saveGState()
        context.setAlpha(CGFloat(t))
        let x = W / 2 - width(of: text) / 2
        let shifted = y + lerp(14, 0, t)
        if index == 2 {
            context.setFillColor(color(0xFFFFFF, 0.92))
            context.addPath(roundedRect(CGRect(x: x - 30, y: shifted - 14, width: width(of: text) + 60, height: 76), 38))
            context.fillPath()
        }
        draw(text, at: CGPoint(x: x, y: shifted), in: context)
        context.restoreGState()
    }
}

func drawCaption(_ text: String, alpha: Double, in context: CGContext) {
    let string = attributed(text, size: 38, weight: .medium, color: color(0xFFFFFF))
    let textWidth = width(of: string)
    let box = CGRect(x: W / 2 - textWidth / 2 - 28, y: H - 112, width: textWidth + 56, height: 66)
    context.saveGState()
    context.setAlpha(CGFloat(alpha))
    context.setFillColor(color(0x0E1A10, 0.62))
    context.addPath(roundedRect(box, 18))
    context.fillPath()
    draw(string, at: CGPoint(x: box.minX + 28, y: box.minY + 11), in: context)
    context.restoreGState()
}

// MARK: - Frames

var footage: [String: Footage] = [:]
var windows: [String: Window] = [:]
for scene in plan.scenes where scene.records {
    footage[scene.id] = Footage(URL(fileURLWithPath: scene.take + "/leaf.mov"))
    guard let still = image(at: scene.take + "/leaf.png") else { fatalError("no still in \(scene.take)") }
    windows[scene.id] = Window(still: still)
}

let canvas = makeContext(Int(W), Int(H))
canvas.translateBy(x: 0, y: H)
canvas.scaleBy(x: 1, y: -1)
let fade = 0.4
var lastScene: (id: String, image: CGImage)?
var previous: (id: String, image: CGImage)?
let frames = Int((plan.duration * Double(plan.fps)).rounded())
let stdout = FileHandle.standardOutput

for index in 0..<frames {
    let time = Double(index) / Double(plan.fps)
    let scene = plan.scenes.last { $0.start <= time + 1e-6 } ?? plan.scenes[0]
    let local = time - scene.start
    if lastScene?.id != scene.id, let lastScene { previous = lastScene }

    canvas.saveGState()
    canvas.translateBy(x: 0, y: H)
    canvas.scaleBy(x: 1, y: -1)
    canvas.draw(background, in: CGRect(x: 0, y: 0, width: W, height: H))
    canvas.restoreGState()

    if let card = scene.card {
        drawCard(card, local: local, in: canvas)
    } else if let window = windows[scene.id], let frame = footage[scene.id]?.frame(at: local) {
        let rect = windowRect(scene, aspect: CGFloat(frame.width) / CGFloat(frame.height))
        canvas.saveGState()
        canvas.concatenate(transform(camera(at: time), window: rect))
        var alpha: CGFloat = 1
        var placed = rect
        if scene.enter {
            let t = ease(local / 0.9)
            alpha = CGFloat(t)
            let grow = lerp(0.94, 1, t)
            placed = CGRect(x: rect.midX - rect.width * grow / 2, y: rect.midY - rect.height * grow / 2 + lerp(30, 0, t),
                            width: rect.width * grow, height: rect.height * grow)
        }
        if scene.terminal?.solo != true { drawWindow(frame, window: window, in: placed, context: canvas, alpha: alpha) }
        canvas.restoreGState()
        if let terminal = scene.terminal { drawTerminal(terminal, time: time, in: canvas) }
    }

    // A cut between two scenes with the same window is invisible; a change of layout dissolves.
    if let previous, previous.id != scene.id, local < fade {
        let before = plan.scenes.first { $0.id == previous.id }!
        if (before.terminal == nil) != (scene.terminal == nil) || before.terminal?.solo != scene.terminal?.solo
            || before.card != nil || scene.card != nil {
            canvas.saveGState()
            canvas.setAlpha(CGFloat(1 - ease(local / fade)))
            canvas.translateBy(x: 0, y: H)
            canvas.scaleBy(x: 1, y: -1)
            canvas.draw(previous.image, in: CGRect(x: 0, y: 0, width: W, height: H))
            canvas.restoreGState()
        }
    }
    lastScene = (scene.id, canvas.makeImage()!)

    for line in scene.lines {
        let start = line.t, end = line.t + line.dur + 0.2
        guard local >= start - 0.1, local <= end + 0.15 else { continue }
        let alpha = min(ease((local - start + 0.1) / 0.15), ease((end + 0.15 - local) / 0.15))
        if scene.card == nil { drawCaption(line.caption, alpha: alpha, in: canvas) }
    }

    stdout.write(Data(bytesNoCopy: canvas.data!, count: Int(W) * Int(H) * 4, deallocator: .none))
    if index % (plan.fps * 5) == 0 { FileHandle.standardError.write(Data("compose \(Int(time)) s\n".utf8)) }
}
