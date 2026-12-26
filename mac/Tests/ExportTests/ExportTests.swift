import XCTest
@testable import ExcalidrawMac

final class ExportTests: XCTestCase {
    func testAgentPaths() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let outside = dir.deletingLastPathComponent()
        try fm.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: outside)
        XCTAssertNotNil(agentPath("drawing.png", cwd: dir, configuredRoot: dir.path))
        XCTAssertNil(agentPath("../drawing.png", cwd: dir, configuredRoot: nil))
        XCTAssertNil(agentPath("link/drawing.png", cwd: dir, configuredRoot: nil))
        XCTAssertNil(agentPath("link", cwd: dir, configuredRoot: nil))
        XCTAssertNil(agentPath(outside.appendingPathComponent("other").path, cwd: dir, configuredRoot: dir.path))
    }

    func testFramePolicy() {
        let local = URL(string: "app://excalidraw/index.html?lang=zh")
        XCTAssertTrue(acceptsEditorMessage(mainFrame: true, url: local))
        XCTAssertFalse(acceptsEditorMessage(mainFrame: false, url: local))
        for path in ["https://excalidraw/index.html", "app://other/index.html", "app://excalidraw/other"] {
            XCTAssertFalse(acceptsEditorMessage(mainFrame: true, url: URL(string: path)))
        }
    }

    func testReplacement() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("image.png")
        let old = Data([1,2]), new = Data([3,4])
        try old.write(to: target)
        do {
            let cancelled = try ExportDestination(target)
            try new.write(to: cancelled.staging)
        }
        XCTAssertEqual(try Data(contentsOf: target), old)
        let failed = try ExportDestination(target)
        try Data().write(to: failed.staging)
        XCTAssertThrowsError(try failed.publish())
        XCTAssertEqual(try Data(contentsOf: target), old)
        let completed = try ExportDestination(target)
        try new.write(to: completed.staging)
        try completed.publish()
        XCTAssertEqual(try Data(contentsOf: target), new)
    }
}
