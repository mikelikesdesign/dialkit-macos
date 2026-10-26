import AppKit
import XCTest
import DialkitmacOSVersionUI

final class VersionPreviewSecurityTests: XCTestCase {
    func testRasterPreviewsAreDownsampledAndUnsupportedDataIsRejected() throws {
        let image = try XCTUnwrap(VersionPreviewDecoder.image(png(width: 1440, height: 800)))
        XCTAssertEqual(image.width, 720)
        XCTAssertEqual(image.height, 400)
        XCTAssertNil(VersionPreviewDecoder.image(Data([1, 2, 3])))
        XCTAssertNil(VersionPreviewDecoder.image(Data(repeating: 0, count: 256 * 1024 + 1)))
        let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")
        XCTAssertNil(VersionPreviewDecoder.image(gif))
    }

    func testSmallCompressedFileCannotDeclareUnboundedDimensions() throws {
        let wide = try png(width: 4097, height: 1)
        XCTAssertLessThan(wide.count, 256 * 1024)
        XCTAssertNil(VersionPreviewDecoder.image(wide))
        XCTAssertNil(VersionPreviewDecoder.image(try png(width: 1, height: 4097)))
    }

    private func png(width: Int, height: Int) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width,
            pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(try XCTUnwrap(bitmap.bitmapData), 0, bitmap.bytesPerRow * height)
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
}
