import XCTest
@testable import FieldpinKit

final class PreviewTests: XCTestCase {
    func testWireSizeAndOrder() throws {
        let image = try XCTUnwrap(Preview.pack(width: 60, height: 80) { x, _ in UInt8((x % 4) * 64) })
        XCTAssertEqual(image.count, 1200)
        XCTAssertEqual(image.first, 0b00011011)
        XCTAssertEqual(image.last, 0b00011011)
        XCTAssertEqual(image.base64EncodedString().count, 1600)
    }

    func testWideFrameHasBarsAndStaysInBounds() throws {
        let image = try XCTUnwrap(Preview.pack(width: 1920, height: 1080) { x, y in
            XCTAssert((0..<1920).contains(x) && (0..<1080).contains(y))
            return 255
        })
        XCTAssertEqual(image.first, 0)
        XCTAssertEqual(image[600], 255)
        XCTAssertNil(Preview.pack(width: 0, height: 1) { _, _ in 22 })
    }
}
