import Darwin
import XCTest
@testable import DialkitmacOSProtocol

final class DialKitSessionKeyTests: XCTestCase {
    func testCredentialRequiresOwnerOnlyRegularFileAndLivePublisher() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else { return }
        defer { close(fd); unlink(path) }

        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        XCTAssertThrowsError(try DialKitSessionKey(reading: path))
        XCTAssertEqual(ftruncate(fd, 32), 0)
        XCTAssertNoThrow(try DialKitSessionKey(reading: path))

        let alias = path + ".link"
        try FileManager.default.createSymbolicLink(atPath: alias, withDestinationPath: path)
        defer { unlink(alias) }
        XCTAssertThrowsError(try DialKitSessionKey(reading: alias))

        XCTAssertEqual(fchmod(fd, 0o640), 0)
        XCTAssertThrowsError(try DialKitSessionKey(reading: path))
        XCTAssertEqual(fchmod(fd, 0o600), 0)
        XCTAssertEqual(flock(fd, LOCK_UN), 0)
        XCTAssertThrowsError(try DialKitSessionKey(reading: path))
    }
}
