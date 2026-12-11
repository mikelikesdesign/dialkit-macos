import XCTest
@testable import DialkitmacOSApp

final class SourceSaveFoldersTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("dk-root-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("App/Sources"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func resolved(_ url: URL?) -> String? { url?.resolvingSymlinksInPath().path }

    func testFindsTheXcodeProjectFolder() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("App/App.xcodeproj"), withIntermediateDirectories: true)
        let file = root.appendingPathComponent("App/Sources/Card.swift").path
        XCTAssertEqual(resolved(SourceSaveFolders.projectRoot(for: file)), resolved(root.appendingPathComponent("App")))
    }

    func testPrefersTheGitCheckoutRoot() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("App/App.xcodeproj"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let file = root.appendingPathComponent("App/Sources/Card.swift").path
        XCTAssertEqual(resolved(SourceSaveFolders.projectRoot(for: file)), resolved(root))
    }

    func testNoProjectMeansNoRoot() {
        XCTAssertNil(SourceSaveFolders.projectRoot(for: root.appendingPathComponent("App/Sources/Card.swift").path))
    }
}
