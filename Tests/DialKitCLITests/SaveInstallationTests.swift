import Foundation
import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSCLI

final class SaveInstallationTests: XCTestCase {
    func testOptInIsRepeatableAndRevocable() throws {
        let manager = FileManager.default
        let dir = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: dir) }
        let project = dir.appendingPathComponent("My App/Demo.xcodeproj")
        let shared = dir.appendingPathComponent("Shared")
        for url in [project, shared] { try manager.createDirectory(at: url, withIntermediateDirectories: true) }
        let original = Data("""
        // !$*UTF8*$!
        { objects = {
            AABBCCDD0011223344556677 /* My App */ = {
                isa = PBXNativeTarget;
                buildPhases = (AABBCCDD0011223344556678 /* Sources */,);
                name = "My App";
                productType = "com.apple.product-type.application";
            };
            AABBCCDD0011223344556678 /* Sources */ = { isa = PBXSourcesBuildPhase; files = (); };
        }; }
        """.utf8)
        let file = project.appendingPathComponent("project.pbxproj")
        try original.write(to: file)
        let args = ["--project", project.path, "--target", "My App"]
        _ = try DialKitCLI.installOutput(arguments: args)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let registry = DialKitSaveRegistry(directory: dir.appendingPathComponent("Save"))
        let installer = SaveInstallation(registry: registry)
        let options = try InstallOptions(arguments: args + ["--enable-save", "--source-root", shared.path])
        func current() throws -> DialKitSaveGrant {
            let ids = try manager.contentsOfDirectory(at: registry.directory, includingPropertiesForKeys: nil)
                .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
            XCTAssertEqual(ids.count, 1)
            return try XCTUnwrap(ids.first.flatMap(registry.read))
        }
        _ = try installer.enable(options)
        let first = try current()
        XCTAssertEqual(first.roots.map(\.path), [project.deletingLastPathComponent().path, shared.path])
        let modified = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(modified.contains("DialKit Debug Save"))
        XCTAssertFalse(modified.contains(first.credential.id.uuidString))
        XCTAssertFalse(modified.contains(dir.path))
        _ = try installer.enable(options)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), modified)
        let second = try current()
        XCTAssertNotEqual(first.credential.id, second.credential.id)
        XCTAssertNil(registry.read(first.credential.id))
        _ = try installer.revoke(["--project", project.path])
        XCTAssertNil(registry.read(second.credential.id))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: registry.directory.appendingPathComponent("Build").path), [])
    }

    func testRejectsUnscopedRootsAndUnsupportedTargets() throws {
        XCTAssertThrowsError(try InstallOptions(arguments: ["--project", "A", "--target", "B", "--source-root", "Other"]))
        XCTAssertThrowsError(try DialKitSaveDirectory(URL(fileURLWithPath: "/")))
        XCTAssertThrowsError(try DialKitSaveDirectory(FileManager.default.homeDirectoryForCurrentUser))
        XCTAssertThrowsError(try SaveInstallation.addBuildPhase(Data("{objects={};}".utf8), target: "Missing"))
    }
}
