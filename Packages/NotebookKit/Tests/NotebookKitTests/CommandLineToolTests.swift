#if os(macOS)
import XCTest
@testable import NotebookKit

/// Install Command Line Tool: the link to the app's leaf command, put in a folder of the shell's PATH, here one of the
/// test's own in place of /usr/local/bin.
final class CommandLineToolTests: XCTestCase {
    private var base: URL!
    private var folder: URL { base.appendingPathComponent("bin") }

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("CommandLineTool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: base)
    }

    private func app(_ name: String) throws -> CommandLineTool {
        let command = base.appendingPathComponent("\(name)/Leaf.app/Contents/Helpers/leaf")
        try FileManager.default.createDirectory(at: command.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: command.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        return CommandLineTool(command: command, link: folder.appendingPathComponent("leaf"))
    }

    func testInstallingLinksToTheAppsCommandAndMakesTheFolder() throws {
        let tool = try app("Applications")
        XCTAssertTrue(tool.isAvailable)
        XCTAssertEqual(tool.status, .free)
        XCTAssertTrue(try tool.makeLink())
        XCTAssertEqual(tool.status, .installed)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: tool.link.path), tool.command.path)
        XCTAssertTrue(try tool.makeLink(), "installing again changes nothing")
        XCTAssertEqual(tool.status, .installed)
    }

    func testALinkToAnotherCopyOfLeafIsReplacedWithoutAsking() throws {
        let old = try app("Downloads")
        XCTAssertTrue(try old.makeLink())
        let tool = try app("Applications")
        XCTAssertEqual(tool.status, .free)
        XCTAssertTrue(try tool.makeLink())
        XCTAssertEqual(tool.status, .installed)
    }

    func testAnotherLeafIsTakenUntilReplaced() throws {
        let tool = try app("Applications")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: tool.link.path, contents: Data("someone else's leaf".utf8))
        XCTAssertEqual(tool.status, .taken)
        XCTAssertTrue(try tool.makeLink())
        XCTAssertEqual(tool.status, .installed)
    }

    func testAFolderOnlyAnAdministratorMayChangeAsksForOne() throws {
        let tool = try app("Applications")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        XCTAssertFalse(try tool.makeLink())
        XCTAssertEqual(tool.status, .free)
    }

    func testAnAppWithoutTheCommandHasNothingToInstall() throws {
        let tool = CommandLineTool(command: base.appendingPathComponent("Leaf.app/Contents/Helpers/leaf"), link: folder.appendingPathComponent("leaf"))
        XCTAssertFalse(tool.isAvailable)
    }
}
#endif
