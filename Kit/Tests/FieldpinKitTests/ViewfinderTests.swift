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
        XCTAssertLessThanOrEqual(raw.count, ViewfinderJPEG.maxDetailBytes)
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
        func frame(_ t: Double, budget: Int = ViewfinderJPEG.maxBytes) throws -> Data {
            try y.withUnsafeMutableBytes { luma in
                try uv.withUnsafeMutableBytes { chroma in
                    let y = vImage_Buffer(data: luma.baseAddress, height: UInt(h), width: UInt(w), rowBytes: stride)
                    let c = vImage_Buffer(data: chroma.baseAddress, height: UInt(h / 2), width: UInt(w / 2), rowBytes: stride)
                    return try XCTUnwrap(sampler.image(y: y, uv: c, video: true, hd: true, time: t, limit: budget))
                }
            }
        }
        let first = try frame(0), settled = try frame(1.2)
        XCTAssertLessThanOrEqual(first.count, 1_392)
        XCTAssertEqual(first[0], settled[0])
        let rgba = try decode(settled), side = Int(settled[0])
        for row in [side / 8, side / 2, side * 7 / 8] {
            let center = (row * side + side / 2) * 4
            XCTAssertGreaterThan(rgba[center], 235)
            XCTAssertLessThan(rgba[center + 1], 15)
            XCTAssertLessThan(rgba[center + 2], 15)
        }
        y = Array(repeating: 205, count: stride * h)
        XCTAssertEqual(try frame(1.3)[0], settled[0])
        for (i, budget) in [512, 920, 1392, 720, 1392].enumerated() {
            let resized = try frame(1.4 + Double(i) / 12, budget: budget)
            XCTAssertLessThanOrEqual(resized.count, budget)
            _ = try decode(resized)
        }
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

    // Move a bright or saturated square in an otherwise gray test card.
    private func card(_ side: Int = 160, tiles: [Int], color: Bool = false,
                      value: UInt8 = 128) throws -> ViewfinderSample {
        var y = [UInt8](repeating: value, count: side * side)
        var uv = [UInt8](repeating: 128, count: y.count / 2)
        for tile in tiles {
            let start = tile / (side / 16) * 16, x = tile % (side / 16) * 16
            if color {
                for row in (start / 2)..<(start / 2 + 8) {
                    for col in stride(from: x + 1, to: x + 16, by: 2) { uv[row*side + col] = 205 }
                }
            } else {
                for row in start..<(start + 16) {
                    for col in x..<(x + 16) { y[row*side + col] = 201 }
                }
            }
        }
        let data = try XCTUnwrap(ViewfinderJPEG.pack(side: side, y: y, uv: uv, budget: 1_360))
        return ViewfinderSample(scan: data, y: y, uv: uv)
    }

    func testLostUpdatesReconstructFromTheLastFullImage() throws {
        let first = try card(tiles: [])
        var sequence = ViewfinderSequence(first: first)
        let abandoned = sequence.encode(try card(tiles: [44]), index: 1)
        XCTAssertEqual(Array(abandoned.prefix(5)), [1, 0, 160, 1, 44])
        let update = sequence.encode(try card(tiles: [36, 54], color: true), index: 3)
        XCTAssertEqual(Array(update.prefix(6)), [1, 0, 160, 2, 36, 54])
        var direct = ViewfinderSequence(first: first)
        XCTAssertEqual(update, direct.encode(try card(tiles: [36, 54], color: true), index: 3))
        XCTAssertTrue(CameraFeed.validUpdate(update, after: 2))
        XCTAssertEqual(sequence.key, 0)
        let pixels = try decode(Data(update.dropFirst(6)))
        for x in [8, 24] {
            let pixel = (8 * 64 + x) * 4
            XCTAssertGreaterThan(pixels[pixel], 210)
            XCTAssertLessThan(pixels[pixel + 1], 100)
        }
        let pan = try card(tiles: [], value: 50)
        XCTAssertEqual(sequence.encode(pan, index: 4), pan.scan)
        XCTAssertEqual(sequence.key, 4)
        let moved = sequence.encode(try card(tiles: [22], value: 50), index: 5)
        XCTAssertEqual(Array(moved.prefix(5)), [1, 4, 160, 1, 22])
        XCTAssertFalse(CameraFeed.validUpdate(moved, after: 3))
        let smaller = try card(96, tiles: [13])
        XCTAssertEqual(sequence.encode(smaller, index: 6), smaller.scan)
    }

    func testPatchDimensionsAndNoiseFloor() throws {
        let first = try card(192, tiles: [])
        XCTAssertNil(try card(192, tiles: [], value: 130).patch(on: first, key: 0))
        XCTAssertNil(try card(192, tiles: [77]).patch(on: first, key: 6))
        for (count, width) in [(1, 64), (16, 64), (17, 80), (25, 80), (26, 96), (36, 96)] {
            let tiles = Array(48..<(48 + count))
            let update = try XCTUnwrap(card(192, tiles: tiles).patch(on: first, key: 2))
            XCTAssertEqual(Array(update.prefix(4)), [1, 2, 192, UInt8(count)])
            XCTAssertEqual(Array(update[4..<(count+4)]), tiles.map(UInt8.init))
            XCTAssertEqual(Int(update[4+count]), width)
            XCTAssertTrue(CameraFeed.validUpdate(update, after: 3))
            XCTAssertLessThanOrEqual(update.count, 810)
            _ = try decode(Data(update.dropFirst(count + 4)))
        }
        XCTAssertNil(try card(192, tiles: Array(48...84)).patch(on: first, key: 1))
    }

    func testRegionsRequireNegotiationAndValidBounds() throws {
        let date = Date(timeIntervalSince1970: 500)
        let next = date.addingTimeInterval(0.2)
        func grant(_ version: Int) throws -> CameraFeed {
            let request = try XCTUnwrap(Packet(["op": "frame", "v": 1, "sid": 13, "id": 81, "t": 500,
                                                "x": 192, "i": version], from: .stillcue, now: 500))
            return try XCTUnwrap(CameraFeed(packet: request, session: 13, sample: date, now: date))
        }
        var modern = try grant(3), legacy = try grant(2)
        let first = try card(tiles: [])
        let update = try XCTUnwrap(card(tiles: [33, 55]).patch(on: first, key: 0))
        XCTAssertTrue(modern.regions)
        XCTAssertFalse(legacy.regions)
        for (i, bad) in [(1, 1), (2, 64), (3, 0), (3, 37), (5, 33), (5, 100), (6, 80), (7, 79)] {
            var data = update
            data[i] = UInt8(bad)
            XCTAssertNil(modern.next(sample: next, bytes: data.base64EncodedString(), now: next))
        }
        XCTAssertFalse(CameraFeed.validUpdate(Data(update.prefix(68)), after: 0))
        XCTAssertNil(legacy.next(sample: next, bytes: update.base64EncodedString(), now: next))
        XCTAssertNotNil(legacy.next(sample: next, bytes: first.scan.base64EncodedString(), now: next))
        XCTAssertEqual(modern.sent, 0)
        XCTAssertNotNil(modern.next(sample: next, bytes: update.base64EncodedString(), now: next))
    }

    func testSharpScansAreBoundedAndIndependentlyDecodable() throws {
        let side = 160
        var seed = UInt64(3)
        for kind in 0..<4 {
            var y = [UInt8](), uv = [UInt8]()
            for i in 0..<(side*side) {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                let v = UInt8(truncatingIfNeeded: seed >> 40)
                switch kind {
                case 0: y.append(i.isMultiple(of: 2) ? 0 : 255)
                case 1: y.append((i % side + i / side).isMultiple(of: 2) ? 255 : 0)
                case 2: y.append(v)
                default: y.append(UInt8(76 + i % side))
                }
                if i.isMultiple(of: 2) { uv.append(kind == 2 ? v : 128) }
            }
            let sharp = try XCTUnwrap(ViewfinderJPEG.detailedScan(side: side, y: y, uv: uv, budget: 1392))
            XCTAssertLessThanOrEqual(sharp.count, 1392)
            _ = try decode(sharp)
            let sample = ViewfinderSample(scan: sharp, y: y, uv: uv)
            _ = try decode(sample.detailed().scan)
            XCTAssertFalse(sample.moved(from: sample))
        }
        let start = try card(tiles: [])
        XCTAssertTrue(try card(tiles: [32, 33, 44]).moved(from: start))
        XCTAssertFalse(try card(96, tiles: []).moved(from: start))
    }

    func testCompanionExposureCannotOutliveNegotiation() throws {
        let date = Date(timeIntervalSince1970: 500)
        func grant(_ version: Int) throws -> CameraFeed {
            let request = try XCTUnwrap(Packet(["op": "frame", "v": 1, "sid": 13, "id": 81, "t": 500,
                                                "x": 192, "i": version], from: .stillcue, now: 500))
            return try XCTUnwrap(CameraFeed(packet: request, session: 13, sample: date, now: date))
        }
        let original = try card(tiles: [34]).scan
        let current = try card(tiles: [46]).scan
        let early = date.addingTimeInterval(0.2)
        let next = date.addingTimeInterval(0.33)
        let payload = current.base64EncodedString()
        for v in 2...6 {
            var stream = try grant(v)
            let packet = try XCTUnwrap(stream.next(sample: next, bytes: payload, earlier: (early, original), now: next))
            XCTAssertEqual(packet["prev"] as? Data, v == 6 ? original : nil)
            XCTAssertFalse(stream.acceptsEarlier(early, sample: next))
        }
        for prior in [date, next, date.addingTimeInterval(0.01), next.addingTimeInterval(1)] {
            var stream = try grant(6)
            let packet = try XCTUnwrap(stream.next(sample: next, bytes: payload, earlier: (prior, original), now: next))
            XCTAssertNil(packet["prev"])
        }
        var stream = try grant(6)
        let packet = try XCTUnwrap(stream.next(sample: next, bytes: payload, earlier: (early, current), now: next))
        XCTAssertNil(packet["prev"])
    }
}
