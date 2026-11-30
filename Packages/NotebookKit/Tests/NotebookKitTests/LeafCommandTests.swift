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

    private func run(_ tool: URL, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        // A Leaf that isn't there: nothing here may open or start one.
        process.environment = ProcessInfo.processInfo.environment.merging(["LEAF_APP": "/nonexistent/Leaf.app"]) { $1 }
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

    func testAnUnknownOptionIsStillRefused() throws {
        let result = try leaf("--new-windows")
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.output.contains("unknown option --new-windows"), result.output)
    }
}
#endif
