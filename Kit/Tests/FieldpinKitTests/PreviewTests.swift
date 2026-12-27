import XCTest
@testable import FieldpinKit

final class PreviewTests: XCTestCase {
    func testKnownColorBlockSharedWithWatch() throws {
        let image = try XCTUnwrap(Preview.pack(width: 48, height: 48, side: 48) { x, _ in
            let t = x % 4
            return Preview.RGB(255 - 85 * t, 0, 85 * t)
        })
        XCTAssertEqual(image.count, 1152)
        XCTAssertEqual(Array(image.prefix(8)), [0, 31, 248, 0, 228, 228, 228, 228])
        XCTAssertEqual(image.base64EncodedString().count, 1536)
    }

    func testSmallFrameOrderAndColors() throws {
        let image = try XCTUnwrap(Preview.pack(width: 32, height: 32, side: 32) { x, y in
            return .init(x >= 16 ? 255 : 0, y >= 16 ? 255 : 0, 0)
        })
        XCTAssertEqual(image.count, 512)
        XCTAssertEqual(Array(image.prefix(2)), [0, 0])
        XCTAssertEqual(Array(image[32..<34]), [248, 0])
        XCTAssertEqual(Array(image[256..<258]), [7, 224])
        XCTAssertEqual(Array(image[288..<290]), [255, 224])
    }

    func testYUVConversion() {
        XCTAssertEqual(Preview.rgb(y: 16, cb: 128, cr: 128, videoRange: true, hd: false), .zero)
        XCTAssertEqual(Preview.rgb(y: 235, cb: 128, cr: 128, videoRange: true, hd: true), .init(repeating: 255))
        XCTAssertEqual(Preview.rgb(y: 76, cb: 85, cr: 255, videoRange: false, hd: false), .init(254, 0, 0))
        XCTAssertEqual(Preview.rgb(y: 54, cb: 99, cr: 255, videoRange: false, hd: true), .init(254, 0, 0))
    }

    func testWideFrameFillsWatchAndStaysInBounds() throws {
        _ = try XCTUnwrap(Preview.pack(width: 1920, height: 1080, side: 48) { x, y in
            XCTAssert((420..<1500).contains(x) && (0..<1080).contains(y))
            return .zero
        })
        XCTAssertNil(Preview.pack(width: 0, height: 1, side: 48) { _, _ in .zero })
        XCTAssertNil(Preview.pack(width: 16, height: 1, side: 999) { _, _ in .zero })
    }
}
