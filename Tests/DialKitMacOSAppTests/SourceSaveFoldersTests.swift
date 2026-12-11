import XCTest
@testable import DialkitmacOSApp

@MainActor
final class SourceSaveFoldersTests: XCTestCase {
    func testDeepestAllowedFolderWins() {
        let allowed = [URL(fileURLWithPath: "/tmp/dk-work"), URL(fileURLWithPath: "/tmp/dk-work/App")]
        XCTAssertEqual(SourceSaveFolders.allowedRoot(for: "/tmp/dk-work/App/Sources/Card.swift", allowed: allowed)?.lastPathComponent, "App")
        XCTAssertEqual(SourceSaveFolders.allowedRoot(for: "/tmp/dk-work/Other/Card.swift", allowed: allowed)?.lastPathComponent, "dk-work")
        XCTAssertNil(SourceSaveFolders.allowedRoot(for: "/tmp/dk-workshop/Card.swift", allowed: allowed))
    }

    func testSuggestsTheProjectFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dk-suggest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("App/Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        let file = sources.appendingPathComponent("Card.swift").path
        XCTAssertEqual(SourceSaveFolders.suggestedRoot(for: file).resolvingSymlinksInPath().path,
                       root.resolvingSymlinksInPath().path)
    }
}
