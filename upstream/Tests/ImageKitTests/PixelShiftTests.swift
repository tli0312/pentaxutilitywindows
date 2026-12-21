import Foundation
@testable import ImageKit

/// A repeatable pseudo-random value from 0 to 1 for a place and colour.
private func texture(_ x: Double, _ y: Double, _ c: Double) -> Double {
    let v = sin(x * 12.9898 + y * 78.233 + c * 37.719) * 43758.5453
    return v - floor(v)
}

/// The test scene: brightness 0.1 to 0.65 for colour `c` at a point, with
/// waves and fine texture in every colour.
private func scene(_ x: Int, _ y: Int, _ c: Int) -> Double {
    let fx = Double(x), fy = Double(y), fc = Double(c)
    return 0.3 + 0.2 * sin(fx * 0.9 + fc) * cos(fy * 0.7) + 0.15 * texture(fx, fy, fc)
}

/// Repeatable normally distributed noise.
private struct Noise {
    var state: UInt64

    mutating func uniform() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return (Double(state >> 11) + 0.5) / Double(UInt64(1) << 53)
    }

    mutating func normal() -> Double {
        let u1: Double = uniform(), u2: Double = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}

private struct Mover {
    let frame: Int
    let x: Int
    let y: Int
    let side: Int
}

/// Four frames of the scene as a sensor shifted by `offsets` would see it.
/// `mover` turns a square of the scene to its opposite in one frame, as if
/// something moved there.
private func makeFrames(width w: Int, height h: Int, offsets: [ShiftOffset], pattern: BayerPattern = .rggb,
                        black: Double = 512, white: Double = 16383, mover: Mover? = nil,
                        noise: Double = 0, seed: UInt64 = 3) -> [BayerFrame] {
    var random = Noise(state: seed)
    var frames: [BayerFrame] = []
    for (k, d) in offsets.enumerated() {
        var values = [UInt16](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let sx = x - d.dx, sy = y - d.dy
                var v: Double = scene(sx, sy, pattern.color(x: x, y: y))
                if let mover, mover.frame == k, sx >= mover.x, sx < mover.x + mover.side,
                   sy >= mover.y, sy < mover.y + mover.side {
                    v = 0.95 - v
                }
                var signal: Double = v * (white - black)
                if noise > 0 { signal += random.normal() * (signal * noise + 9).squareRoot() }
                values[y * w + x] = UInt16(max(0, min(65535, (signal + black).rounded())))
            }
        }
        frames.append(BayerFrame(width: w, height: h, values: values))
    }
    return frames
}

private let otherOrders: [[ShiftOffset]] = [
    [ShiftOffset(0, 0), ShiftOffset(1, 0), ShiftOffset(1, 1), ShiftOffset(0, 1)],
    [ShiftOffset(0, 0), ShiftOffset(-1, 0), ShiftOffset(-1, -1), ShiftOffset(0, -1)],
    [ShiftOffset(0, 0), ShiftOffset(0, -1), ShiftOffset(1, -1), ShiftOffset(1, 0)],
]

final class PixelShiftTests {
    func testCandidatesForBayerSensorsOnly() {
        XCTAssertEqual(PixelShift.candidates(pattern: .rggb).count, 96)
        XCTAssertTrue(PixelShift.candidates(pattern: BayerPattern([0, 1, 1, 1])).isEmpty)
        for pattern in [BayerPattern.rggb, .bggr, .grbg, .gbrg] {
            XCTAssertTrue(PixelShift.roles(pattern: pattern, offsets: PixelShift.pentaxDefaultOffsets) != nil)
        }
    }

    func testFindsHowTheFramesWereShifted() {
        for offsets in [PixelShift.pentaxDefaultOffsets] + otherOrders {
            let frames = makeFrames(width: 48, height: 48, offsets: offsets)
            XCTAssertEqual(PixelShift.detectOffsets(frames, pattern: .rggb), offsets)
        }
        let noisy = makeFrames(width: 48, height: 48, offsets: otherOrders[0], noise: 0.5)
        XCTAssertEqual(PixelShift.detectOffsets(noisy, pattern: .rggb), otherOrders[0])
    }

    func testStillSceneMergesToFullColour() {
        let w = 48, h = 48
        let offsets = PixelShift.pentaxDefaultOffsets
        let frames = makeFrames(width: w, height: h, offsets: offsets)
        guard let result = PixelShift.merge(frames, pattern: .rggb, offsets: offsets,
                                            black: [512, 512, 512, 512], white: 16383, motion: .off) else {
            XCTFail("no result")
            return
        }
        XCTAssertEqual(result.width, w)
        XCTAssertTrue(result.motion.isEmpty)
        XCTAssertEqual(result.motionShare, 0)
        var worst: Double = 0
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) {
                for c in 0..<3 {
                    let expected: Double = scene(x, y, c) * 65535
                    worst = max(worst, abs(Double(result.rgb[(y * w + x) * 3 + c]) - expected))
                }
            }
        }
        XCTAssertTrue(worst <= 3, "largest difference \(worst)")
    }

    func testMovementIsFoundAndFilledFromOneFrame() {
        let w = 96, h = 96
        let offsets = otherOrders[0]
        let frames = makeFrames(width: w, height: h, offsets: offsets,
                                mover: Mover(frame: 2, x: 40, y: 40, side: 16), noise: 0.5)
        guard let result = PixelShift.merge(frames, pattern: .rggb, offsets: offsets,
                                            black: [512, 512, 512, 512], white: 16383, motion: .normal) else {
            XCTFail("no result")
            return
        }
        XCTAssertEqual(result.motion.count, w * h)
        var inside = 0, outside = 0
        for y in 0..<h {
            for x in 0..<w where result.motion[y * w + x] > 0 {
                if x >= 40, x < 56, y >= 40, y < 56 { inside += 1 }
                if x < 34 || x >= 62 || y < 34 || y >= 62 { outside += 1 }
            }
        }
        XCTAssertTrue(inside >= 16 * 16 * 9 / 10, "\(inside) of 256 moving pixels found")
        XCTAssertTrue(outside <= 20, "\(outside) still pixels marked")
        XCTAssertTrue(result.motionShare > 0.02 && result.motionShare < 0.2, "share \(result.motionShare)")
    }

    func testRenderAppliesBalanceExposureAndCurve() {
        let grey = PixelShiftResult(width: 1, height: 1, rgb: [32768, 32768, 32768], motion: [],
                                    offsets: [], motionShare: 0)
        let plain = PixelShift.render(grey, whiteBalance: [1, 1, 1], matrix: nil)
        for c in 0..<3 { XCTAssertTrue(abs(Int(plain[c]) - 48196) <= 30, "got \(plain[c])") }
        let brighter = PixelShift.render(grey, whiteBalance: [1, 1, 1], matrix: nil, exposure: 1)
        XCTAssertEqual(brighter, [65535, 65535, 65535])
        let dim = PixelShiftResult(width: 1, height: 1, rgb: [16384, 32768, 32768], motion: [],
                                   offsets: [], motionShare: 0)
        let balanced = PixelShift.render(dim, whiteBalance: [2, 1, 1], matrix: nil)
        XCTAssertTrue(abs(Int(balanced[0]) - Int(balanced[1])) <= 2, "\(balanced)")
    }

    func testDownsampleAndUpright() {
        let small = PixelShift.downsample([0, 2, 4, 6, 2, 4, 6, 8], width: 4, height: 2, channels: 1, maxSide: 2)
        XCTAssertEqual(small.width, 2)
        XCTAssertEqual(small.height, 1)
        XCTAssertEqual(small.values, [2, 6])

        let values: [Int] = [0, 1, 2, 3, 4, 5]
        let clockwise = PixelShift.upright(values, width: 3, height: 2, channels: 1, flip: 6)
        XCTAssertEqual(clockwise.width, 2)
        XCTAssertEqual(clockwise.values, [3, 0, 4, 1, 5, 2])
        let anticlockwise = PixelShift.upright(values, width: 3, height: 2, channels: 1, flip: 5)
        XCTAssertEqual(anticlockwise.values, [2, 5, 1, 4, 0, 3])
        XCTAssertEqual(PixelShift.upright(values, width: 3, height: 2, channels: 1, flip: 3).values, [5, 4, 3, 2, 1, 0])
        XCTAssertEqual(PixelShift.upright(values, width: 3, height: 2, channels: 1, flip: 0).values, values)
        XCTAssertEqual(PixelShift.tiffOrientation(flip: 6), 6)
        XCTAssertEqual(PixelShift.tiffOrientation(flip: 5), 8)
        XCTAssertEqual(PixelShift.tiffOrientation(flip: 0), 1)
    }
}
