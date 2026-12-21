import Foundation
@testable import ImageKit

/// A dark frame with gentle noise, made the same way every run.
private func darkFrame(width: Int, height: Int, base: UInt8 = 6, seed: UInt32 = 1) -> [UInt8] {
    var values = [UInt8](repeating: 0, count: width * height)
    var state: UInt32 = seed
    for i in 0..<values.count {
        state = state &* 1_664_525 &+ 1_013_904_223
        values[i] = base &+ UInt8(truncatingIfNeeded: (state >> 24) % 5)
    }
    return values
}

final class HotPixelTests: XCTestCase {
    func testFindsBrightSpotsAndCountsASpreadSpotOnce() {
        let width = 200, height = 120
        var values = darkFrame(width: width, height: height)
        values[30 * width + 40] = 250
        values[80 * width + 150] = 120
        // A spot a RAW converter spread over a 2 × 2 block, all the same level.
        for (x, y) in [(100, 60), (101, 60), (100, 61), (101, 61)] { values[y * width + x] = 200 }
        // A pixel on the edge is left out: it has no neighbours on one side.
        values[0 * width + 10] = 255

        let scan = HotPixelFinder.scan(values: values, width: width, height: height)
        let found: Set<HotPixel> = Set(scan.pixels)
        XCTAssertEqual(scan.pixels.count, 3)
        XCTAssertTrue(found.contains(HotPixel(x: 40, y: 30, level: 250)))
        XCTAssertTrue(found.contains(HotPixel(x: 150, y: 80, level: 120)))
        XCTAssertTrue(scan.pixels.contains { $0.level == 200 && (100...101).contains($0.x) && (60...61).contains($0.y) })
        XCTAssertFalse(scan.looksLit)
        XCTAssertFalse(scan.truncated)
    }

    func testSensitivityChangesTheThreshold() {
        let width = 100, height = 100
        var values = darkFrame(width: width, height: height)
        values[50 * width + 50] = 30
        let low = HotPixelFinder.scan(values: values, width: width, height: height, sensitivity: .low)
        let high = HotPixelFinder.scan(values: values, width: width, height: height, sensitivity: .high)
        XCTAssertTrue(low.pixels.isEmpty, "level 30 is below the low threshold")
        XCTAssertEqual(high.pixels.count, 1)
        XCTAssertTrue(high.threshold < low.threshold)
    }

    func testRGBAUsesTheBrightestChannel() {
        let width = 20, height = 20
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) { rgba[4 * i + 3] = 255 }
        let spot = (10 * width + 10) * 4
        rgba[spot + 2] = 220 // a blue-only hot pixel
        let scan = HotPixelFinder.scan(rgba: rgba, width: width, height: height)
        XCTAssertEqual(scan.pixels, [HotPixel(x: 10, y: 10, level: 220)])
    }

    func testLitFrameIsFlagged() {
        let width = 60, height = 60
        let values = darkFrame(width: width, height: height, base: 120)
        let scan = HotPixelFinder.scan(values: values, width: width, height: height)
        XCTAssertTrue(scan.looksLit)
    }

    func testCountStopsAtTheMaximum() {
        let width = 400, height = 400
        var values = [UInt8](repeating: 0, count: width * height)
        // A checkerboard of bright pixels: every other one is a peak.
        for y in stride(from: 1, to: height - 1, by: 2) {
            for x in stride(from: 1, to: width - 1, by: 2) { values[y * width + x] = 255 }
        }
        let scan = HotPixelFinder.scan(values: values, width: width, height: height)
        XCTAssertTrue(scan.truncated)
        XCTAssertEqual(scan.pixels.count, HotPixelFinder.maximumCount)
    }

    func testCompareFindsNewStillAndGone() {
        let before: [HotPixel] = [HotPixel(x: 10, y: 10, level: 200), HotPixel(x: 500, y: 300, level: 90)]
        let now: [HotPixel] = [HotPixel(x: 11, y: 10, level: 210), HotPixel(x: 900, y: 40, level: 150)]
        let result = HotPixelFinder.compare(now, with: before)
        XCTAssertEqual(result.still, [HotPixel(x: 11, y: 10, level: 210)], "moved by one pixel still counts as the same")
        XCTAssertEqual(result.new, [HotPixel(x: 900, y: 40, level: 150)])
        XCTAssertEqual(result.gone, [HotPixel(x: 500, y: 300, level: 90)])
    }

    func testTinyOrShortInputDoesNotCrash() {
        XCTAssertTrue(HotPixelFinder.scan(values: [1, 2], width: 2, height: 1).pixels.isEmpty)
        XCTAssertTrue(HotPixelFinder.scan(values: [], width: 50, height: 50).pixels.isEmpty)
    }
}

final class SharpnessTests: XCTestCase {
    /// Black and white stripes, softened by a box blur of `blur` pixels.
    private func stripes(width: Int, height: Int, blur: Int) -> [UInt8] {
        var row = [Double](repeating: 0, count: width)
        for x in 0..<width { row[x] = (x / 6) % 2 == 0 ? 30 : 220 }
        var soft = row
        if blur > 0 {
            for x in 0..<width {
                var total = 0.0, count = 0.0
                for dx in -blur...blur where x + dx >= 0 && x + dx < width {
                    total += row[x + dx]; count += 1
                }
                soft[x] = total / count
            }
        }
        var out = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width { out[y * width + x] = UInt8(soft[x].rounded()) }
        }
        return out
    }

    func testSharpScoresHigherThanBlurred() {
        let sharp = Sharpness.score(luma: stripes(width: 96, height: 40, blur: 0), width: 96, height: 40)
        let soft = Sharpness.score(luma: stripes(width: 96, height: 40, blur: 2), width: 96, height: 40)
        let softer = Sharpness.score(luma: stripes(width: 96, height: 40, blur: 4), width: 96, height: 40)
        XCTAssertTrue(sharp > soft)
        XCTAssertTrue(soft > softer)
    }

    func testFlatPatchScoresZero() {
        let flat = [UInt8](repeating: 128, count: 40 * 40)
        XCTAssertEqual(Sharpness.score(luma: flat, width: 40, height: 40), 0)
    }

    func testBestFindsThePeakBetweenSettings() {
        // Highest at +4, and +8 beats 0, so the peak lies a little above +4.
        let scores: [Int: [Double]] = [-8: [10, 12], -4: [30, 28], 0: [60, 62], 4: [90, 88], 8: [70, 72]]
        guard let best = Sharpness.best(scores) else {
            XCTFail("no result")
            return
        }
        XCTAssertEqual(best.value, 4)
        XCTAssertTrue(best.peak > 4 && best.peak < 6)
    }

    func testBestAtTheEdgeHasNoFit() {
        let scores: [Int: [Double]] = [-2: [5], -1: [4], 0: [3]]
        let best = Sharpness.best(scores)
        XCTAssertEqual(best?.value, -2)
        XCTAssertEqual(best?.peak, -2)
    }

    func testBestIgnoresEmptySettings() {
        let scores: [Int: [Double]] = [0: [], 3: [1]]
        XCTAssertEqual(Sharpness.best(scores)?.value, 3)
        XCTAssertNil(Sharpness.best([:]))
    }
}
