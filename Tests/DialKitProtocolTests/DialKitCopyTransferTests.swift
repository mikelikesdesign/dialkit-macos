import XCTest
@testable import DialkitmacOSProtocol

final class DialKitCopyTransferTests: XCTestCase {
    func testUnicodeCanCrossChunkBoundariesAndFramesStayBounded() throws {
        let text = String(repeating: "x", count: DialKitCopyTransfer.chunkBytes - 1) + "🌟\n\"text\""
        let data = Data(text.utf8)
        let split = DialKitCopyTransfer.chunkBytes
        var transfer = DialKitCopyTransfer()
        let first = data.subdata(in: 0..<split)
        XCTAssertNil(try transfer.append(index: 0, chunk: first, isLast: false))
        XCTAssertEqual(try transfer.append(index: 1, chunk: data.subdata(in: split..<data.count), isLast: true), text)
        let frame = DialKitAgentMessage.copyInstructionChunk(requestID: UUID(), index: 0, data: first, isLast: false)
        var wire = try DialKitWireCodec.encode(frame)
        XCTAssertLessThan(wire.count, DialKitWireCodec.maximumFrameBytes)
        XCTAssertEqual(try DialKitWireCodec.decodeAvailableMessages(from: &wire, as: DialKitAgentMessage.self), [frame])
    }

    func testRejectsOutOfOrderEmptyOversizedAndInvalidUTF8Chunks() throws {
        for (index, data, last) in [(1, Data([65]), false), (0, Data(), false),
                                   (0, Data(repeating: 65, count: DialKitCopyTransfer.chunkBytes + 1), false),
                                   (0, Data([0xFF]), true)] {
            var transfer = DialKitCopyTransfer()
            XCTAssertThrowsError(try transfer.append(index: index, chunk: data, isLast: last))
        }
        var finished = DialKitCopyTransfer()
        XCTAssertEqual(try finished.append(index: 0, chunk: Data([65]), isLast: true), "A")
        XCTAssertThrowsError(try finished.append(index: 1, chunk: Data([66]), isLast: true))
    }

    func testAggregateSizeLimitRejectsEndlessChunks() throws {
        var transfer = DialKitCopyTransfer()
        let chunk = Data(repeating: 65, count: DialKitCopyTransfer.chunkBytes)
        let count = DialKitCopyTransfer.maximumBytes / chunk.count
        for index in 0..<count { XCTAssertNil(try transfer.append(index: index, chunk: chunk, isLast: false)) }
        XCTAssertThrowsError(try transfer.append(index: count, chunk: Data([65]), isLast: true))
    }
}
