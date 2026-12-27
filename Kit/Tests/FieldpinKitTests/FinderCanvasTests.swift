import Accelerate
import Foundation
import XCTest
@testable import FieldpinKit

final class FinderCanvasTests: XCTestCase {
    // A larger, nonrepeating scene lets a pan reveal new pixels at its edges.
    // A fixed seed and a smooth interpolation avoid relying on photo assets.
    private static let stride = 736
    private static let panorama: [UInt8] = {
        let small = stride / 8
        var seed: UInt32 = 147
        var source = (0..<(small * small)).map { _ -> UInt8 in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return 64 + UInt8(seed >> 25)
        }
        var output = [UInt8](repeating: 0, count: stride * stride)
        let status = source.withUnsafeMutableBytes { input in
            output.withUnsafeMutableBytes { result in
                var a = vImage_Buffer(data: input.baseAddress, height: UInt(small), width: UInt(small), rowBytes: small)
                var b = vImage_Buffer(data: result.baseAddress, height: UInt(stride), width: UInt(stride), rowBytes: stride)
                return vImageScale_Planar8(&a, &b, nil, vImage_Flags(kvImageNoFlags))
            }
        }
        precondition(status == kvImageNoError)
        return output
    }()

    private func shot(_ side: Int = 400, x: Int = 0, y: Int = 0,
                      pixels: [UInt8]? = nil, color: UInt8 = 128) throws -> FinderShot {
        let plane = pixels ?? Self.panorama
        let pitch = pixels == nil ? Self.stride : side
        let margin = (pitch - side) / 2
        let offset = (margin - y) * pitch + margin - x
        let uv = [UInt8](repeating: color, count: (side + 16) * side / 2)
        return try plane.withUnsafeBytes { luma in
            try uv.withUnsafeBytes { chroma in
                let a = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: luma.baseAddress?.advanced(by: offset)),
                                      height: UInt(side), width: UInt(side), rowBytes: pitch)
                let b = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: chroma.baseAddress),
                                      height: UInt(side / 2), width: UInt(side / 2), rowBytes: side + 16)
                return try XCTUnwrap(FinderShot(light: a, color: b, video: false, hd: false, display: side - 10))
            }
        }
    }

    private func tiles(_ data: Data, serial: Int, span: Int) throws -> [Int] {
        XCTAssertLessThanOrEqual(data.count, 2_720)
        let packet = try XCTUnwrap(data.count >= 7 && data.first == 2 ? data : nil)
        XCTAssertEqual(Int(packet[1]) * 256 + Int(packet[2]), serial)
        XCTAssertLessThanOrEqual(packet[5], 4)
        let start = 7 + 2 * Int(packet[5]), end = start + Int(packet[6])
        let atlas = try XCTUnwrap(end <= packet.count ? Array(packet[start..<end]).map(Int.init) : nil)
        XCTAssertLessThanOrEqual(atlas.count, 49)
        XCTAssertEqual(atlas, Set(atlas).sorted())
        XCTAssertTrue(atlas.allSatisfy { $0 < span * span })
        if atlas.isEmpty {
            XCTAssertEqual(packet.count, end)
        } else {
            let columns = max(2, Int(ceil(sqrt(Double(atlas.count)))))
            XCTAssertEqual(packet.dropFirst(end).first, UInt8(columns * 32))
            XCTAssertGreaterThanOrEqual(packet.count, end + 2 + 16 * columns * columns)
        }
        return atlas
    }

    func testTranslationDirectionAndSearchLimits() throws {
        for side in [400, 464] {
            let still = try shot(side)
            let limit = side / 4
            for (x, y) in [(0, 0), (-3, 2), (limit, -limit), (-limit, limit)] {
                let next = try shot(side, x: x, y: y)
                let shift = try XCTUnwrap(FinderMotion.offset(from: still.y, to: next.y, side: side))
                XCTAssertEqual(shift.x, x)
                XCTAssertEqual(shift.y, y)
            }
            let outside = try shot(side, x: limit + 1)
            XCTAssertNil(FinderMotion.offset(from: still.y, to: outside.y, side: side))
            XCTAssertNil(FinderMotion.offset(from: still.y, to: [], side: side))
        }
        XCTAssertNil(FinderMotion.offset(from: [], to: [], side: Int.max))
    }

    func testPanUsesCameraReferenceAcrossRepeatedOddShifts() throws {
        var canvas = FinderCanvas()
        let start = try shot()
        let anchor = try XCTUnwrap(canvas.next(start))
        XCTAssertEqual(anchor.first, 3)
        XCTAssertLessThanOrEqual(anchor.count, 2_720)
        XCTAssertEqual(canvas.serial, 1)
        let recent = try [shot(x: 3, y: -1), shot(x: 6, y: -2)]
        for step in 1...9 {
            let next = try shot(x: step * 9, y: -step * 3)
            let serial = canvas.serial
            let packet = try XCTUnwrap(canvas.next(next, recent: step == 1 ? recent : []))
            let updated = try tiles(packet, serial: serial, span: 13)
            XCTAssertEqual(Int(packet[3]) - 128, 9)
            XCTAssertEqual(Int(packet[4]) - 128, -3)
            // The leftmost visible pixel at the equator has no source after
            // a nine-pixel pan. Its tile must arrive in this same transfer.
            XCTAssertTrue(updated.contains((200 / 32) * 13))
            XCTAssertEqual(canvas.serial, serial + 1)
            if step == 1 {
                XCTAssertEqual(packet[5], 2)
                XCTAssertEqual(Array(packet.dropFirst(7).prefix(4)), [131, 127, 134, 126])
            }
        }
    }

    func testFractionalPanAccumulatesFromAcceptedReference() throws {
        let a = try shot(), b = try shot(x: 1)
        var canvas = FinderCanvas()
        _ = try XCTUnwrap(canvas.next(a))
        var total = 0
        for quarter in 1...4 {
            var light = a.y
            for i in light.indices {
                light[i] = UInt8(((4 - quarter) * Int(a.y[i]) + quarter * Int(b.y[i]) + 2) / 4)
            }
            let current = try shot(pixels: light)
            let packet = try XCTUnwrap(canvas.next(current))
            _ = try tiles(packet, serial: quarter, span: 13)
            total += Int(packet[3]) - 128
            XCTAssertEqual(packet[4], 128)
        }
        XCTAssertEqual(total, 1)
    }

    func testStillFrameFillsCenterFirstAndThenStops() throws {
        let still = try shot(pixels: Array(repeating: 128, count: 400 * 400))
        var canvas = FinderCanvas()
        let first = try XCTUnwrap(canvas.next(still))
        XCTAssertEqual(first.first, 3)
        var painted = Set<Int>()
        var done = false
        for _ in 0..<8 {
            let serial = canvas.serial
            let packet = try XCTUnwrap(canvas.next(still))
            let updated = try tiles(packet, serial: serial, span: 13)
            XCTAssertEqual(Array(packet[3...5]), [128, 128, 0])
            if painted.isEmpty { XCTAssertTrue(updated.contains(6 * 13 + 6)) }
            XCTAssertTrue(painted.isDisjoint(with: updated))
            painted.formUnion(updated)
            if updated.isEmpty {
                done = true
                break
            }
        }
        XCTAssertTrue(done)
        for position in 0..<(13 * 13) {
            let x = position % 13 * 32 + 16 - 200
            let y = position / 13 * 32 + 16 - 200
            if x * x + y * y <= 195 * 195 { XCTAssertTrue(painted.contains(position)) }
        }
    }

    func testIsolatedSubjectRefreshesBothLocationsWithoutAPan() throws {
        func subject(_ x: Int) throws -> FinderShot {
            var y = [UInt8](repeating: 32, count: 400 * 400)
            for row in 194..<220 {
                for col in x..<(x + 26) { y[row * 400 + col] = 224 }
            }
            return try shot(pixels: y)
        }
        let first = try subject(66), next = try subject(162)
        XCTAssertNil(FinderMotion.offset(from: first.y, to: next.y, side: 400))
        var canvas = FinderCanvas()
        _ = try XCTUnwrap(canvas.next(first))
        var discarded = canvas
        _ = try XCTUnwrap(discarded.next(next))
        XCTAssertEqual(canvas.serial, 1)
        let packet = try XCTUnwrap(canvas.next(next))
        let updated = try tiles(packet, serial: 1, span: 13)
        XCTAssertEqual(Array(packet[3...5]), [128, 128, 0])
        XCTAssertTrue(updated.contains(6 * 13 + 2))
        XCTAssertTrue(updated.contains(6 * 13 + 5))
    }

    func testCutsAndDisplayChangesReplaceTheWholeFrame() throws {
        let gray = [UInt8](repeating: 120, count: 400 * 400)
        let first = try shot(pixels: gray, color: 88)
        let hueCut = try shot(pixels: gray, color: 168)
        let lightCut = try shot(pixels: Array(repeating: 215, count: gray.count), color: 168)
        XCTAssertEqual(first.y, hueCut.y)
        var canvas = FinderCanvas()
        for frame in [first, hueCut, lightCut, try shot(464)] {
            let packet = try XCTUnwrap(canvas.next(frame))
            XCTAssertEqual(packet.first, 3)
            XCTAssertLessThanOrEqual(packet.count, 2_720)
            XCTAssertEqual(Int(packet[1]) * 256 + Int(packet[2]), canvas.serial)
        }
    }
}

extension FinderCanvasTests {
    // Two halves of the same panorama moving in opposite directions force
    // local registration. A global translation cannot satisfy both halves.
    private func parallax(_ side: Int, distance: Int) throws -> FinderShot {
        let margin = (Self.stride - side) / 2
        var pixels = [UInt8](repeating: 0, count: side * side)
        for row in 0..<side {
            let dx = row < side / 2 ? distance : -distance
            let start = (row + margin) * Self.stride + margin - dx
            pixels[row * side..<(row + 1) * side] = Self.panorama[start..<start + side]
        }
        return try shot(side, pixels: pixels)
    }

    func testRegionalModeKeepsMeasuredPansAndStationaryRefinements() throws {
        var standard = FinderCanvas(), optIn = FinderCanvas()
        let first = try shot()
        for frame in [first, first, first] {
            let normal = try XCTUnwrap(standard.next(frame))
            XCTAssertEqual(optIn.next(frame, regional: true), normal)
        }
        let recent = try [2, 4, 6, 8].map { try shot(x: $0, y: 0) }
        let end = try shot(x: 10, y: 0)
        let pan = try XCTUnwrap(optIn.next(end, recent: recent, regional: true))
        XCTAssertEqual(pan, standard.next(end, recent: recent))
        XCTAssertEqual(pan[0], 2)
        XCTAssertEqual(Array(pan[3...5]), [138, 128, 4])
        XCTAssertEqual(Array(pan[7..<15]), [130, 128, 132, 128, 134, 128, 136, 128])
    }

    func testRegionalUpdatesRespectReferenceAndRecoverFromACut() throws {
        for side in [400, 464] {
            var canvas = FinderCanvas()
            let first = try shot(side)
            let key = try XCTUnwrap(canvas.next(first, regional: true))
            XCTAssertEqual(key.first, 3)
            let split = try parallax(side, distance: 5)
            var legacy = canvas
            XCTAssertEqual(legacy.next(split)?.first, 3)
            var tentative = canvas
            let update = try XCTUnwrap(tentative.next(split, regional: true))
            XCTAssertEqual(canvas.serial, 1)
            try checkRegions(update, side: side, reference: canvas.serial)
            XCTAssertEqual(canvas.next(split, regional: true), update)
            XCTAssertEqual(canvas.serial, 2)
            let cut = try shot(side, color: 224)
            let replacement = try XCTUnwrap(canvas.next(cut, regional: true))
            XCTAssertEqual(Array(replacement.prefix(3)), [3, 0, 3])
            XCTAssertEqual(canvas.serial, 3)
        }
    }

    // Decode the two grids independently of the sender and check that a
    // clipped draw on the watch never exceeds its source or destination.
    private func checkRegions(_ data: Data, side: Int, reference: Int) throws {
        XCTAssertLessThanOrEqual(data.count, 2_720)
        let bytes = try XCTUnwrap(data.count >= 7 && data.first == 4 ? data.map(Int.init) : nil)
        XCTAssertEqual(bytes[1] * 256 + bytes[2], reference)
        XCTAssertLessThanOrEqual(abs(bytes[3] - 128), 12)
        XCTAssertLessThanOrEqual(abs(bytes[4] - 128), 12)
        let moves = bytes[5], updates = bytes[6]
        XCTAssertTrue((1...30).contains(moves))
        XCTAssertLessThanOrEqual(moves + updates, 144)
        let span = (side + 31) / 32
        var at = 7, last = -1
        var motion = Set<Int>(), offsets = Set([bytes[3] - 128])
        for _ in 0..<moves {
            let pos = try XCTUnwrap(bytes.dropFirst(at).first)
            let code = try XCTUnwrap(bytes.dropFirst(at + 1).first)
            at += 2
            var w = 1, h = 1
            var x = code / 15 - 7, y = code % 15 - 7
            if code == 255 {
                let dims = try XCTUnwrap(bytes.dropFirst(at).first)
                w = dims / 16 + 1
                h = dims % 16 + 1
                x = try XCTUnwrap(bytes.dropFirst(at + 1).first) - 128
                y = try XCTUnwrap(bytes.dropFirst(at + 2).first) - 128
                at += 3
            } else { XCTAssertLessThan(code, 225) }
            XCTAssertGreaterThan(pos, last)
            last = pos
            XCTAssertLessThanOrEqual(pos % span + w, span)
            XCTAssertLessThanOrEqual(pos / span + h, span)
            XCTAssertLessThanOrEqual(max(abs(x), abs(y)), 24)
            offsets.insert(x)
            for j in 0..<h {
                for i in 0..<w { XCTAssertTrue(motion.insert(pos + j * span + i).inserted) }
            }
        }
        XCTAssertTrue(offsets.contains(5))
        XCTAssertTrue(offsets.contains(-5))
        if updates == 0 {
            XCTAssertEqual(at, bytes.count)
            return
        }
        let scan = at + 3 * updates
        let width = try XCTUnwrap(bytes.dropFirst(scan).first)
        XCTAssertTrue((64...208).contains(width) && width % 16 == 0)
        XCTAssertGreaterThanOrEqual(bytes.count, scan + 2 + width * width / 64)
        let grid = side / 16, columns = width / 16
        var fresh = Set<Int>(), atlas = Set<Int>()
        for _ in 0..<updates {
            let dims = bytes[at + 1], pos = bytes[at] + 256 * (dims / 64), source = bytes[at + 2]
            let w = dims / 8 % 8 + 1, h = dims % 8 + 1
            at += 3
            XCTAssertLessThanOrEqual(pos % grid + w, grid)
            XCTAssertLessThanOrEqual(pos / grid + h, grid)
            XCTAssertLessThanOrEqual(source % columns + w, columns)
            XCTAssertLessThanOrEqual(source / columns + h, columns)
            for j in 0..<h {
                for i in 0..<w {
                    XCTAssertTrue(fresh.insert(pos + j * grid + i).inserted)
                    XCTAssertTrue(atlas.insert(source + j * columns + i).inserted)
                }
            }
        }
    }
}
