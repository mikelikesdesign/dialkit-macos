import XCTest
import DialkitmacOSProtocol
@testable import DialkitmacOSApp

final class SourceSaveFoldersTests: XCTestCase {
    private var root: URL!
    private var registry: DialKitSaveRegistry!
    private var grant: DialKitSaveGrant!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("dk-root-\(UUID())").resolvingSymlinksInPath()
        let project = root.appendingPathComponent("App/App.xcodeproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        registry = DialKitSaveRegistry(directory: root.appendingPathComponent("registry"))
        grant = try DialKitSaveGrant(project: project, target: "Demo", additionalRoots: [])
        try registry.register(grant)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func session() throws -> SourceSaveSession {
        let nonce = UUID()
        return try XCTUnwrap(SourceSaveSession(registry: registry, id: grant.credential.id, challenge: nonce,
                                              proof: grant.credential.proof(nonce)))
    }

    func testWrongKeyReplayAndPayloadTamperingFail() throws {
        let key = grant.credential
        let nonce = UUID()
        let wrong = DialKitSaveCredential()
        for proof in [wrong.proof(nonce), key.proof(UUID()), Data()] {
            XCTAssertNil(SourceSaveSession(registry: registry, id: key.id, challenge: nonce, proof: proof))
        }
        let session = try session()
        let data = try JSONEncoder().encode(DialKitSavePayload(requestID: UUID(), panelID: UUID(),
            site: .init(file: "/tmp/view.swift", line: 1, modelType: "Card"), edits: []))
        let proof = key.proof(session.challenge, payload: data)
        XCTAssertNotNil(session.validate(data, proof: proof))
        XCTAssertNil(session.validate(data + Data(" ".utf8), proof: proof))
        XCTAssertNil(try self.session().validate(data, proof: proof))
        session.invalidate()
        XCTAssertFalse(session.isCurrent)
    }

    func testRevokedAndReplacedCheckoutsCannotSave() throws {
        let session = try session()
        XCTAssertTrue(session.isCurrent)
        let folder = grant.roots[0].url
        try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("Old"))
        try FileManager.default.createDirectory(at: grant.project.url, withIntermediateDirectories: true)
        XCTAssertFalse(session.isCurrent)
        let nonce = UUID()
        XCTAssertNil(SourceSaveSession(registry: registry, id: grant.credential.id, challenge: nonce,
                                       proof: grant.credential.proof(nonce)))
        _ = try registry.revoke(project: grant.project.url)
        XCTAssertNil(registry.read(grant.credential.id))
    }
}
