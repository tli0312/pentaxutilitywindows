import Foundation
@testable import ImageKit

/// A plain sky as a camera sees it at f/16: lens falloff toward the corners,
/// a slight gradient from left to right, gentle noise, and soft dust shadows.
private func skyFrame(width: Int, height: Int, base: Double = 180, falloff: Double = 0.3, noise: UInt32 = 3,
                      seed: UInt32 = 7, spots: [(x: Int, y: Int, r: Double, depth: Double)] = []) -> [UInt8] {
    var values = [UInt8](repeating: 0, count: width * height)
    var state: UInt32 = seed
    let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2
    let reach = cx * cx + cy * cy
    for y in 0..<height {
        for x in 0..<width {
            let dx = Double(x) - cx, dy = Double(y) - cy
            var v = base * (1 - falloff * (dx * dx + dy * dy) / reach)
            v *= 1 + 0.05 * (Double(x) / Double(width) - 0.5)
            for spot in spots {
                let d = (Double(x - spot.x) * Double(x - spot.x) + Double(y - spot.y) * Double(y - spot.y)).squareRoot()
                if d < spot.r + 2 {
                    let edge: Double = d <= spot.r ? 1 : (spot.r + 2 - d) / 2
                    v *= 1 - spot.depth / 100 * edge
                }
            }
            if noise > 1 {
                state = state &* 1_664_525 &+ 1_013_904_223
                v += Double((state >> 24) % noise) - Double(noise - 1) / 2
            }
            values[y * width + x] = UInt8(max(0, min(255, v.rounded())))
        }
    }
    return values
}

/// Linear values (0 to 255) as 8-bit sRGB RGBA, as a photo is handed over.
private func srgbRGBA(_ linear: [UInt8]) -> [UInt8] {
    var rgba = [UInt8](repeating: 255, count: linear.count * 4)
    for i in 0..<linear.count {
        let x = Double(linear[i]) / 255
        let e = x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055
        let v = UInt8(max(0, min(255, (e * 255).rounded())))
        rgba[4 * i] = v; rgba[4 * i + 1] = v; rgba[4 * i + 2] = v
    }
    return rgba
}

private func near(_ spot: DustSpot, _ x: Int, _ y: Int, within: Int = 3) -> Bool {
    abs(spot.x - x) <= within && abs(spot.y - y) <= within
}

final class DustFinderTests: XCTestCase {
    func testFindsDustAndLeavesTheEdgeOut() {
        let spots: [(x: Int, y: Int, r: Double, depth: Double)] = [
            (150, 100, 8, 20), (420, 260, 5, 12), (300, 330, 12, 6), (3, 200, 4, 30),
        ]
        let values = skyFrame(width: 600, height: 400, spots: spots)
        let scan = DustFinder.scan(values: values, width: 600, height: 400)
        XCTAssertEqual(scan.spots.count, 3)
        XCTAssertTrue(scan.usable)
        XCTAssertFalse(scan.truncated)
        guard scan.spots.count == 3 else { return }
        // Darkest first.
        XCTAssertTrue(near(scan.spots[0], 150, 100))
        XCTAssertTrue(abs(scan.spots[0].depth - 20) < 1.5, "depth \(scan.spots[0].depth)")
        XCTAssertTrue((8...12).contains(scan.spots[0].radius), "radius \(scan.spots[0].radius)")
        XCTAssertEqual(scan.spots[0].grade, .noticeable)
        XCTAssertTrue(near(scan.spots[1], 420, 260))
        XCTAssertTrue(near(scan.spots[2], 300, 330))
        XCTAssertEqual(scan.spots[2].grade, .faint)
        XCTAssertFalse(scan.spots.contains { $0.x < 12 }, "a spot on the edge is left out")
        XCTAssertEqual(scan.enhanced.count, scan.enhancedWidth * scan.enhancedHeight)
    }

    func testSensitivityDecidesTheFaintSpots() {
        let spots: [(x: Int, y: Int, r: Double, depth: Double)] = [(150, 100, 8, 20), (300, 330, 12, 6)]
        let values = skyFrame(width: 600, height: 400, spots: spots)
        let low = DustFinder.scan(values: values, width: 600, height: 400, sensitivity: .low)
        let high = DustFinder.scan(values: values, width: 600, height: 400, sensitivity: .high)
        XCTAssertEqual(low.spots.count, 1, "a 6 % spot is below the low threshold")
        XCTAssertEqual(high.spots.count, 2)
        XCTAssertTrue(high.threshold < low.threshold)
    }

    func testFalloffAndGradientAloneFindNothing() {
        let values = skyFrame(width: 600, height: 400, falloff: 0.4)
        for sensitivity in DustFinder.Sensitivity.allCases {
            let scan = DustFinder.scan(values: values, width: 600, height: 400, sensitivity: sensitivity)
            XCTAssertTrue(scan.spots.isEmpty, "\(sensitivity.title) found \(scan.spots.count)")
            XCTAssertTrue(scan.usable)
        }
    }

    func testLargePhotoIsMeasuredSmallButReportedFullSize() {
        let spots: [(x: Int, y: Int, r: Double, depth: Double)] = [(500, 400, 30, 16), (1500, 900, 20, 30)]
        let values = skyFrame(width: 2000, height: 1200, seed: 3, spots: spots)
        let scan = DustFinder.scan(values: values, width: 2000, height: 1200)
        XCTAssertEqual(DustFinder.binFactor(width: 2000, height: 1200), 2)
        XCTAssertEqual(scan.width, 2000)
        XCTAssertEqual(scan.enhancedWidth, 1000)
        XCTAssertEqual(scan.spots.count, 2)
        guard scan.spots.count == 2 else { return }
        XCTAssertTrue(near(scan.spots[0], 1500, 900, within: 4))
        XCTAssertEqual(scan.spots[0].grade, .dark)
        XCTAssertTrue(near(scan.spots[1], 500, 400, within: 4))
        XCTAssertTrue((26...36).contains(scan.spots[1].radius), "radius \(scan.spots[1].radius)")
    }

    func testBusyDarkAndBrightPhotosAreFlagged() {
        let textured = DustFinder.scan(values: skyFrame(width: 600, height: 400, noise: 60), width: 600, height: 400)
        XCTAssertTrue(textured.looksBusy)
        XCTAssertFalse(textured.usable)

        let shadow = DustFinder.scan(values: skyFrame(width: 600, height: 400, spots: [(300, 200, 80, 20)]),
                                     width: 600, height: 400)
        XCTAssertTrue(shadow.largeAreas > 0)
        XCTAssertTrue(shadow.looksBusy)

        let dark = DustFinder.scan(values: skyFrame(width: 600, height: 400, base: 5), width: 600, height: 400)
        XCTAssertTrue(dark.looksTooDark)

        let white = DustFinder.scan(values: [UInt8](repeating: 255, count: 600 * 400), width: 600, height: 400)
        XCTAssertTrue(white.looksClipped)
        XCTAssertTrue(white.spots.isEmpty)
    }

    func testRGBAGivesTheSameSpots() {
        let width = 600, height = 400
        let values = skyFrame(width: width, height: height, spots: [(150, 100, 8, 20), (420, 260, 5, 12)])
        let fromValues = DustFinder.scan(values: values, width: width, height: height)
        let fromRGBA = DustFinder.scan(rgba: srgbRGBA(values), width: width, height: height)
        XCTAssertEqual(fromRGBA.spots.count, fromValues.spots.count)
        guard fromRGBA.spots.count == fromValues.spots.count else { return }
        for (a, b) in zip(fromRGBA.spots, fromValues.spots) {
            XCTAssertTrue(near(a, b.x, b.y, within: 2), "\(a) and \(b)")
            XCTAssertTrue(abs(a.depth - b.depth) < 1, "\(a.depth) and \(b.depth)")
        }
    }

    func testDepthIsAShareOfTheLightNearWhite() {
        // A spot that blocks 10 % of the light on a nearly white sky. In
        // sRGB values it is only about 4 to 5 % darker.
        let width = 600, height = 400
        let values = skyFrame(width: width, height: height, base: 215, falloff: 0.1, spots: [(300, 200, 10, 10)])
        let scan = DustFinder.scan(rgba: srgbRGBA(values), width: width, height: height)
        XCTAssertEqual(scan.spots.count, 1)
        guard let spot = scan.spots.first else { return }
        XCTAssertTrue(near(spot, 300, 200))
        XCTAssertTrue(abs(spot.depth - 10) < 1.5, "depth \(spot.depth)")
        XCTAssertTrue(scan.usable)
        XCTAssertEqual(DustFinder.depthScale, "light")
    }

    func testCompareFindsNewStillAndGone() {
        let before = [DustSpot(x: 100, y: 100, radius: 8, depth: 6), DustSpot(x: 500, y: 300, radius: 5, depth: 4)]
        let now = [DustSpot(x: 104, y: 98, radius: 8, depth: 7), DustSpot(x: 900, y: 600, radius: 10, depth: 14)]
        let result = DustFinder.compare(now, with: before, tolerance: 6)
        XCTAssertEqual(result.still, [now[0]])
        XCTAssertEqual(result.new, [now[1]])
        XCTAssertEqual(result.gone, [before[1]])
        XCTAssertEqual(DustFinder.tolerance(width: 6000, height: 4000), 30)
        XCTAssertEqual(DustFinder.tolerance(width: 600, height: 400), 6)
    }

    func testGradesAndVerdict() {
        XCTAssertEqual(DustGrade(depth: 14.9), .faint)
        XCTAssertEqual(DustGrade(depth: 15), .noticeable)
        XCTAssertEqual(DustGrade(depth: 25), .dark)
        func spots(_ depths: [Double]) -> [DustSpot] { depths.map { DustSpot(x: 0, y: 0, radius: 5, depth: $0) } }
        XCTAssertEqual(DustVerdict(spots([4, 8, 14.9])), .clean)
        XCTAssertEqual(DustVerdict(spots([16, 8])), .light)
        XCTAssertEqual(DustVerdict(spots([15, 17, 19, 21])), .cleanSoon)
        XCTAssertEqual(DustVerdict(spots([26])), .cleanSoon)
        // A K-1 check at f/22 whose spots didn't show at f/8.
        XCTAssertEqual(DustVerdict(spots([16.1, 14.0, 13.8, 12.7, 11.7, 8.8, 7.5, 7.5, 7.4])), .light)
    }

    func testTinyOrShortInputDoesNotCrash() {
        XCTAssertTrue(DustFinder.scan(values: [1, 2, 3], width: 2, height: 2).spots.isEmpty)
        XCTAssertTrue(DustFinder.scan(values: [], width: 100, height: 100).spots.isEmpty)
        XCTAssertTrue(DustFinder.scan(rgba: [0, 0, 0, 255], width: 100, height: 100).spots.isEmpty)
    }
}
