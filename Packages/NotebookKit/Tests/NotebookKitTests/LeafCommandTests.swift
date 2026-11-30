#if os(macOS)
import XCTest

/// The leaf command's options as you type them: `-n` and `--new-window` open notes in windows of their own, and say
/// so in `--help`; they need a note, and don't take a folder. What reaches Leaf is in `NoteWindowTests`.
final class LeafCommandTests: XCTestCase {
    private static var built: URL?

    /// Tools/leaf.swift, built once for these tests.
    private func leaf() throws -> URL {
        if let built = Self.built { return built }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Tools/leaf.swift").standardizedFileURL
        let product = FileManager.default.temporaryDirectory.appendingPathComponent("leaf-\(UUID().uuidString)")
        let result = try run(URL(fileURLWithPath: "/usr/bin/xcrun"), ["swiftc", "-Onone", "-o", product.path, source.path])
        XCTAssertEqual(result.status, 0, result.output)
        Self.built = product
        return product
    }

    /// `app`: the Leaf the command opens, by default one that isn't there: nothing here may open or start one.
    private func run(_ tool: URL, _ arguments: [String], app: String? = "/nonexistent/Leaf.app") throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["LEAF_APP"] = app
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func leaf(_ arguments: String...) throws -> (status: Int32, output: String) {
        try run(leaf(), arguments)
    }

    func testHelpSaysHowToOpenANoteInAWindowOfItsOwn() throws {
        let help = try leaf("--help")
        XCTAssertEqual(help.status, 0)
        XCTAssertTrue(help.output.contains("Usage: leaf [-n] [path ...]"), help.output)
        XCTAssertTrue(help.output.contains("-n, --new-window"), help.output)
    }

    func testDashNNeedsANote() throws {
        for flag in ["-n", "--new-window"] {
            let result = try leaf(flag)
            XCTAssertEqual(result.status, 1)
            XCTAssertTrue(result.output.contains("name a note"), "\(flag): \(result.output)")
        }
    }

    func testDashNDoesntTakeAFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("leaf-folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try leaf("-n", folder.path)
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.output.contains("a folder opens in Leaf's window"), result.output)
    }

    /// As Install Command Line Tool leaves it: a link in the shell's PATH to the command in Leaf.app/Contents/Helpers,
    /// which opens that Leaf, wherever it is.
    func testTheCommandInAnAppOpensThatApp() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("leaf-app-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let app = base.appendingPathComponent("Somewhere/Leaf.app")
        let helpers = app.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.Leaf", "CFBundleShortVersionString": "9.8", "CFBundleVersion": "7"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try FileManager.default.copyItem(at: leaf(), to: helpers.appendingPathComponent("leaf"))
        let link = base.appendingPathComponent("bin/leaf")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: helpers.appendingPathComponent("leaf"))

        let result = try run(link, ["--version"], app: nil)
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.hasPrefix("leaf 9.8 (7), "), result.output)
        XCTAssertTrue(result.output.hasSuffix("Somewhere/Leaf.app\n"), result.output)
    }

    func testAnUnknownOptionIsStillRefused() throws {
        let result = try leaf("--new-windows")
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.output.contains("unknown option --new-windows"), result.output)
    }
}
#endif
