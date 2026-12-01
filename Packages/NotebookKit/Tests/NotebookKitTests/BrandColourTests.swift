#if os(macOS)
import XCTest

/// Leaf green stays Leaf green whatever accent is chosen in System Settings: what Leaf draws itself takes
/// `Theme.accent`, never the system's accent, which upstream's code reaches for and a merge could bring back.
final class BrandColourTests: XCTestCase {
    func testLeafDrawnColoursTakeLeafGreen() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/NotebookKit").standardizedFileURL
        // AppKit's ring around the row of a right-click menu, imitated, follows System Settings as AppKit's own does.
        let followsSystem = ["UI/SidebarController.swift": "NSColor.controlAccentColor.setStroke()",
                             "UI/Menus/GlassMenu+AppKit.swift": "ring.borderColor = NSColor.controlAccentColor.cgColor"]
        var found: [String] = []
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let path = String(file.standardizedFileURL.path.dropFirst(sources.path.count + 1))
            // On iPhone and iPad the system has no accent of its own: SwiftUI's accent colour is the asset there.
            guard !path.hasPrefix("UI/iOS/"), !path.hasSuffix("+UIKit.swift") else { continue }
            for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated()
            where ["accentColor", "controlAccentColor", "(.tint)"].contains(where: line.contains) {
                if let allowed = followsSystem[path], line.contains(allowed) { continue }
                found.append("\(path):\(number + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(found, [], "use Theme.accent")
    }
}
#endif
