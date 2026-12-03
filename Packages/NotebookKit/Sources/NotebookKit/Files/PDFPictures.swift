import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// A picture Notebook put on a PDF page: a stamp whose look is the picture, so every PDF app shows it where it was
/// put. Its entry (`/NotebookPicture`) has where it is and how far it is turned, for Notebook to move it again.
struct PDFPicture: Equatable, Sendable {
    var id: String
    /// Measured from the top left of the page's crop box, in points, before it is turned.
    var frame: CGRect
    /// Turned about its middle, clockwise as seen, in radians.
    var rotation: CGFloat = 0

}

/// A picture as it goes into a PDF: JPEG, and the transparency of one that has some.
struct PictureImage: Equatable, Sendable {
    var jpeg: Data
    var width: Int
    var height: Int
    var isGray = false
    /// One byte for each pixel, row by row from the top, when it isn't opaque all over.
    var alpha: Data?

    /// The pixels, to show it.
    var cgImage: CGImage? {
        guard let provider = CGDataProvider(data: jpeg as CFData),
              let opaque = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        guard let alpha, alpha.count == width * height else { return opaque }
        // Put the transparency back: the colour as it was over white, and each pixel's alpha.
        let bytesPerRow = width * 4
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return opaque }
        context.draw(opaque, in: CGRect(x: 0, y: 0, width: width, height: height))
        alpha.withUnsafeBytes { (mask: UnsafeRawBufferPointer) in
            for index in 0..<(width * height) {
                let a = Int(mask[index])
                let pixel = pixels + index * 4
                for channel in 0..<3 {
                    // Over white, c = a·colour + (1 − a)·255: the colour premultiplied is c − (255 − a).
                    pixel[channel] = UInt8(max(0, Int(pixel[channel]) - (255 - a)))
                }
                pixel[3] = UInt8(a)
            }
        }
        return context.makeImage() ?? opaque
    }

    /// The longest side a picture keeps: as sharp as a whole page wide on a Retina screen, without the 12 megapixels
    /// of a photo.
    static let largestSide = 2048

    /// From pixels, at most `largestSide` across.
    static func make(from image: CGImage) -> PictureImage? {
        let scale = min(1, CGFloat(largestSide) / CGFloat(max(image.width, image.height, 1)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let colour = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        colour.interpolationQuality = .high
        colour.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        colour.fill(rect)
        colour.draw(image, in: rect)
        var alpha: Data?
        if ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo),
           let mask = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            mask.interpolationQuality = .high
            mask.draw(image, in: rect)
            if let bytes = mask.data?.assumingMemoryBound(to: UInt8.self) {
                var values = Data(count: width * height)
                var isOpaque = true
                values.withUnsafeMutableBytes { (alphas: UnsafeMutableRawBufferPointer) in
                    for index in 0..<(width * height) {
                        let value = bytes[index * 4 + 3]
                        alphas[index] = value
                        if value < 255 { isOpaque = false }
                    }
                }
                if !isOpaque { alpha = values }
            }
        }
        guard let flattened = colour.makeImage() else { return nil }
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, flattened, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return PictureImage(jpeg: jpeg as Data, width: width, height: height, alpha: alpha)
    }
}

enum PDFPictures {
    static let key = PDFAnnotationKey(rawValue: "/NotebookPicture")

    /// The pictures Notebook put on the page, and their stamps.
    static func pictures(on page: PDFPage) -> [(annotation: PDFAnnotation, picture: PDFPicture)] {
        page.annotations.compactMap { annotation in
            guard let value = annotation.value(forAnnotationKey: key) as? String, let picture = parse(value) else { return nil }
            return (annotation, picture)
        }
    }

    static func parse(_ entry: String) -> PDFPicture? {
        var values: [String: String] = [:]
        for part in entry.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 { values[pair[0]] = pair[1] }
        }
        guard let id = values["id"], !id.isEmpty,
              let x = values["x"].flatMap(Double.init), let y = values["y"].flatMap(Double.init),
              let width = values["w"].flatMap(Double.init), let height = values["h"].flatMap(Double.init), width > 0, height > 0 else { return nil }
        return PDFPicture(id: id, frame: CGRect(x: x, y: y, width: width, height: height), rotation: values["r"].flatMap(Double.init).map { CGFloat($0) } ?? 0)
    }

    /// The box a picture takes on its page once turned, measured from the top left of the crop box.
    static func bounds(of picture: PDFPicture) -> CGRect {
        guard picture.rotation != 0 else { return picture.frame }
        let center = CGPoint(x: picture.frame.midX, y: picture.frame.midY)
        let turn = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: picture.rotation).translatedBy(x: -center.x, y: -center.y)
        return picture.frame.applying(turn)
    }

    /// The pictures of the pictures Notebook put in a PDF, by their ids, read from the file's own objects: PDFKit
    /// doesn't hand out an annotation's look. A JPEG comes out as it went in.
    static func images(in document: CGPDFDocument, pages: Set<Int>? = nil) -> [String: PictureImage] {
        var found: [String: PictureImage] = [:]
        forEachPicture(in: document, pages: pages) { annotation, picture in
            var appearances: CGPDFDictionaryRef?
            var normal: CGPDFStreamRef?
            guard CGPDFDictionaryGetDictionary(annotation, "AP", &appearances), let appearances,
                  CGPDFDictionaryGetStream(appearances, "N", &normal), let normal,
                  let image = firstImage(in: normal, depth: 0) else { return }
            found[picture.id] = image
        }
        return found
    }

    private static func forEachPicture(in document: CGPDFDocument, pages: Set<Int>?, _ body: (CGPDFDictionaryRef, PDFPicture) -> Void) {
        for number in 1...max(document.numberOfPages, 1) {
            guard pages?.contains(number - 1) ?? true, let page = document.page(at: number), let dictionary = page.dictionary else { continue }
            var annotations: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dictionary, "Annots", &annotations), let annotations else { continue }
            for index in 0..<CGPDFArrayGetCount(annotations) {
                var annotation: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(annotations, index, &annotation), let annotation,
                      let entry = string(in: annotation, "NotebookPicture"), let picture = parse(entry) else { continue }
                body(annotation, picture)
            }
        }
    }

    /// The first picture a look draws, looked for through the forms it draws too.
    private static func firstImage(in form: CGPDFStreamRef, depth: Int) -> PictureImage? {
        guard depth < 4, let dictionary = CGPDFStreamGetDictionary(form) else { return nil }
        var resources: CGPDFDictionaryRef?
        var objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return nil }
        var streams: [CGPDFStreamRef] = []
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?
            if CGPDFObjectGetValue(object, .stream, &stream), let stream { streams.append(stream) }
            return true
        }, nil)
        for stream in streams {
            guard let inner = CGPDFStreamGetDictionary(stream) else { continue }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(inner, "Subtype", &subtype), let subtype else { continue }
            switch String(cString: subtype) {
            case "Image":
                if let image = image(from: stream) { return image }
            case "Form":
                if let image = firstImage(in: stream, depth: depth + 1) { return image }
            default:
                break
            }
        }
        return nil
    }

    private static func image(from stream: CGPDFStreamRef) -> PictureImage? {
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { return nil }
        var width: CGPDFInteger = 0, height: CGPDFInteger = 0
        guard CGPDFDictionaryGetInteger(dictionary, "Width", &width), CGPDFDictionaryGetInteger(dictionary, "Height", &height), width > 0, height > 0 else { return nil }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format) as Data? else { return nil }
        var alpha: Data?
        var mask: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(dictionary, "SMask", &mask), let mask {
            var maskFormat = CGPDFDataFormat.raw
            if let values = CGPDFStreamCopyData(mask, &maskFormat) as Data?, maskFormat == .raw, values.count == Int(width * height) { alpha = values }
        }
        var space: UnsafePointer<CChar>?
        let isGray = CGPDFDictionaryGetName(dictionary, "ColorSpace", &space) && space.map { String(cString: $0) } == "DeviceGray"
        if format == .jpegEncoded {
            return PictureImage(jpeg: data, width: Int(width), height: Int(height), isGray: isGray, alpha: alpha)
        }
        // Written again by another app without its JPEG: plain pixels, eight bits each.
        let components = isGray ? 1 : 3
        guard format == .raw, data.count == Int(width * height) * components,
              let provider = CGDataProvider(data: data as CFData),
              let pixels = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 8 * components, bytesPerRow: Int(width) * components,
                                   space: isGray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              var made = PictureImage.make(from: pixels) else { return nil }
        made.alpha = alpha
        return made
    }

    private static func string(in dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &value), let value, let text = CGPDFStringCopyTextString(value) else { return nil }
        return text as String
    }
}
