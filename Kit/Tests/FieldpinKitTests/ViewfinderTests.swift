import Accelerate
import Foundation
import ImageIO
import XCTest
@testable import FieldpinKit

final class ViewfinderTests: XCTestCase {
    // Assemble the same baseline stream as the watch. Decode using a second
    // platform implementation so invalid entropy coding cannot pass by length.
    private func restore(_ d: Data) -> Data {
        let q = Int(d[1]), n = d[0]
        var b = Data([255,216,255,224,0,16,74,70,73,70,0,1,1,0,0,1,0,1,0,0])
        for (ix, table) in [JPEGTables.luma, JPEGTables.chroma].enumerated() {
            b.append(contentsOf: [255,219,0,67,UInt8(ix)])
            b.append(contentsOf: ViewfinderJPEG.quantizers(table, quality: q).map(UInt8.init))
        }
        b.append(contentsOf: [255,192,0,17,8,0,n,0,n,3,1,34,0,2,17,1,3,17,1])
        for (id, table) in [(0, JPEGTables.lightDC), (16, JPEGTables.lightAC),
                            (1, JPEGTables.colorDC), (17, JPEGTables.colorAC)] {
            b.append(contentsOf: [255,196,0,UInt8(table.count + 3),UInt8(id)])
            b.append(contentsOf: table.map(UInt8.init))
        }
        b.append(contentsOf: [255,218,0,12,3,1,0,2,17,3,17,0,63,0])
        b.append(d.dropFirst(2))
        b.append(contentsOf: [255,217])
        return b
    }

    private func decode(_ raw: Data) throws -> [UInt8] {
        XCTAssertLessThanOrEqual(raw.count, 1_392)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(restore(raw) as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0,
            [kCGImageSourceShouldCacheImmediately: true] as CFDictionary))
        XCTAssertEqual(CGImageSourceGetStatus(source), .statusComplete)
        XCTAssertEqual(image.width, Int(raw[0]))
        XCTAssertEqual(image.height, Int(raw[0]))
        let side = image.width
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        try rgba.withUnsafeMutableBytes { p in
            let context = try XCTUnwrap(CGContext(data: p.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return rgba
    }

    func testGrayCardMatchesGarminFixture() throws {
        let y = [UInt8](repeating: 128, count: 96 * 96)
        let uv = [UInt8](repeating: 128, count: y.count / 2)
        let packed = try XCTUnwrap(ViewfinderJPEG.pack(side: 96, y: y, uv: uv, budget: 920))
        XCTAssertEqual(packed.dropFirst(2), Data(Array(repeating: [40, 162, 138, 0] as [UInt8], count: 36).joined()))
        XCTAssertNil(ViewfinderJPEG.pack(side: 97, y: y, uv: uv, budget: 920))
        XCTAssertNil(ViewfinderJPEG.pack(side: 96, y: y, uv: [], budget: 920))
        XCTAssertNil(ViewfinderJPEG.pack(side: 96, y: y, uv: uv, budget: 1900))
    }

    func testNoisySamplesStillYieldCompleteScans() throws {
        var state: UInt64 = 127
        func noise(_ count: Int) -> [UInt8] {
            (0..<count).map { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1
                return UInt8(truncatingIfNeeded: state >> 56)
            }
        }
        for budget in [512, 760, 1010, 1360] {
            for _ in 0..<6 {
                let scan = try XCTUnwrap(ViewfinderJPEG.pack(side: 64, y: noise(4096), uv: noise(2048), budget: budget))
                XCTAssertLessThanOrEqual(scan.count, budget)
                _ = try decode(scan)
            }
        }
    }

    func testEverySizeDecodesAndHoldsDirection() throws {
        for side in ViewfinderJPEG.sides {
            var y = [UInt8](repeating: 42, count: side * side)
            for row in 0..<side {
                for x in 0..<(side / 2) { y[row * side + x] = row < side / 2 ? 205 : 128 }
            }
            let uv = [UInt8](repeating: 128, count: y.count / 2)
            let raw = try XCTUnwrap(ViewfinderJPEG.pack(side: side, y: y, uv: uv, budget: 1360))
            for i in 2..<raw.count where raw[i] == 255 {
                XCTAssertTrue(i + 1 < raw.count && raw[i + 1] == 0)
            }
            let rgba = try decode(raw)
            func value(_ x: Int, _ y: Int) -> Int { Int(rgba[(side * side * y / 4 + side * x / 4) * 4]) }
            XCTAssertEqual(value(1, 1), 205, accuracy: 9)
            XCTAssertEqual(value(3, 1), 42, accuracy: 9)
            XCTAssertEqual(value(1, 3), 128, accuracy: 9)
        }
    }

    func testPaddedNV12CropColorAndAdaptiveMotion() throws {
        // Portrait buffer with non-image row padding. The centered area is red.
        let stride = 400, w = 352, h = 640
        var y = [UInt8](repeating: 0, count: stride * h)
        var uv = [UInt8](repeating: 0, count: stride * h / 2)
        for row in 144..<496 {
            for x in 0..<w { y[row * stride + x] = 63 }
        }
        for row in 72..<248 {
            for x in 0..<(w / 2) {
                let i = row * stride + x * 2
                uv[i] = 102
                uv[i + 1] = 240
            }
        }
        var sampler = ViewfinderSampler()
        func frame(_ t: Double) throws -> Data {
            try y.withUnsafeMutableBytes { luma in
                try uv.withUnsafeMutableBytes { chroma in
                    let y = vImage_Buffer(data: luma.baseAddress, height: UInt(h), width: UInt(w), rowBytes: stride)
                    let c = vImage_Buffer(data: chroma.baseAddress, height: UInt(h / 2), width: UInt(w / 2), rowBytes: stride)
                    return try XCTUnwrap(sampler.image(y: y, uv: c, video: true, hd: true, time: t))
                }
            }
        }
        let first = try frame(0), settled = try frame(1.2)
        XCTAssertLessThanOrEqual(first.count, 760)
        XCTAssertTrue(first[0] < settled[0])
        let rgba = try decode(settled), side = Int(settled[0])
        for row in [side / 8, side / 2, side * 7 / 8] {
            let center = (row * side + side / 2) * 4
            XCTAssertGreaterThan(rgba[center], 235)
            XCTAssertLessThan(rgba[center + 1], 15)
            XCTAssertLessThan(rgba[center + 2], 15)
        }
        y = Array(repeating: 205, count: stride * h)
        XCTAssertLessThan(try frame(1.3)[0], settled[0])
    }

    func testNativeBurstExpiresAndCannotChangeProtocol() throws {
        let now = Date(timeIntervalSince1970: 500)
        let request = try XCTUnwrap(Packet(["op": "frame", "v": 1, "sid": 13, "id": 81, "t": 500,
                                            "x": 192, "i": 2], from: .stillcue, now: 500))
        let y = [UInt8](repeating: 128, count: 128 * 128)
        let uv = [UInt8](repeating: 128, count: y.count / 2)
        let raw = try XCTUnwrap(ViewfinderJPEG.pack(side: 128, y: y, uv: uv, budget: 920)).base64EncodedString()
        XCTAssertNil(CameraFeed(packet: request, session: 99, sample: now, now: now))
        var feed = try XCTUnwrap(CameraFeed(packet: request, session: 13, sample: now, now: now))
        XCTAssertEqual(feed.limit, 6)
        XCTAssertTrue(feed.native)
        XCTAssertFalse(feed.active(at: now.addingTimeInterval(4)))
        for i in 1...6 {
            let next = now.addingTimeInterval(0.3 * Double(i))
            XCTAssertNil(feed.next(sample: next, bytes: "bad", now: next))
            let packet = try XCTUnwrap(feed.next(sample: next, bytes: raw, now: next))
            XCTAssertEqual(packet["op"] as? String, "jpg")
            XCTAssertEqual(packet["jpg"] as? String, raw)
            XCTAssertNil(packet["rgb"])
            XCTAssertEqual(packet["i"] as? Int, i)
            XCTAssertNil(feed.next(sample: next, bytes: raw, now: next))
        }
        XCTAssertFalse(feed.active(at: now.addingTimeInterval(2)))
    }
}
