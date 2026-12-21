import Foundation
@testable import ImageKit

/// The share of a Gaussian blur's light on the far side of `z` sigmas.
private func phi(_ z: Double) -> Double { 0.5 * (1 + erf(z / 2.squareRoot())) }

/// A straight edge leaning `degrees`, blurred by `sigma` pixels, from `low`
/// on the left (or top) to `high`.
private func edge(size n: Int, degrees: Double, sigma: Double, vertical: Bool = true,
                  low: Double = 0.05, high: Double = 0.8) -> [Float] {
    let t = tan(degrees * Double.pi / 180), c = cos(degrees * Double.pi / 180)
    var out = [Float](repeating: 0, count: n * n)
    let mid = Double(n) / 2
    for y in 0..<n {
        for x in 0..<n {
            let along = vertical ? Double(y) : Double(x)
            let across = vertical ? Double(x) : Double(y)
            let d = (across - (mid + t * (along - mid))) * c
            out[y * n + x] = Float(low + (high - low) * phi(d / sigma))
        }
    }
    return out
}

/// A dark square turned `degrees` on white, blurred by `sigma` pixels.
private func square(width: Int, height: Int, side: Double, degrees: Double, sigma: Double) -> [Float] {
    let c = cos(degrees * Double.pi / 180), s = sin(degrees * Double.pi / 180)
    var out = [Float](repeating: 0, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            let dx = Double(x) - Double(width) / 2, dy = Double(y) - Double(height) / 2
            let u = dx * c + dy * s, v = -dx * s + dy * c
            let inside = (phi((u + side / 2) / sigma) - phi((u - side / 2) / sigma))
                * (phi((v + side / 2) / sigma) - phi((v - side / 2) / sigma))
            out[y * width + x] = Float(0.8 - 0.77 * inside)
        }
    }
    return out
}

/// A small repeatable random source, so the noisy tests give the same pixels every run.
private struct Wobble {
    var state: UInt32
    mutating func uniform() -> Double {
        state = state &* 1664525 &+ 1013904223
        return Double(state >> 8) / 16777216
    }
    /// Roughly Gaussian, mean 0 and spread 1.
    mutating func gaussian() -> Double {
        (uniform() + uniform() + uniform() + uniform() - 2) * 3.0.squareRoot()
    }
}

/// Adds paper texture (`grain`, a share of the brightness) and sensor noise
/// (`spread` at full white, growing with the square root of brightness).
private func noisy(_ picture: [Float], spread: Double, grain: Double, seed: UInt32, high: Double = 0.8) -> [Float] {
    var wobble = Wobble(state: seed)
    return picture.map { value in
        var v = Double(value) * (1 + grain * wobble.gaussian())
        v += spread * (max(v, 0) / high).squareRoot() * wobble.gaussian()
        return Float(v)
    }
}

/// Rebuilds every other pixel, chequerboard fashion, from its four neighbours,
/// the way a raw converter fills in a Bayer sensor with no anti-aliasing filter.
private func aliased(_ picture: [Float], size n: Int) -> [Float] {
    var out = picture
    for y in 0..<n {
        for x in 0..<n where (x + y) % 2 == 1 {
            var sum: Float = 0, count: Float = 0
            for (yy, xx) in [(y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)] where yy >= 0 && yy < n && xx >= 0 && xx < n {
                sum += picture[yy * n + xx]
                count += 1
            }
            out[y * n + x] = sum / count
        }
    }
    return out
}

/// A straight edge whose position along each row is moved by `offset(row)` pixels.
private func shifted(size n: Int, degrees: Double, sigma: Double, offset: (Int) -> Double) -> [Float] {
    let t = tan(degrees * Double.pi / 180), c = cos(degrees * Double.pi / 180)
    var out = [Float](repeating: 0, count: n * n)
    let mid = Double(n) / 2
    for y in 0..<n {
        let shift = offset(y)
        for x in 0..<n {
            let d = (Double(x) - (mid + t * (Double(y) - mid)) - shift) * c
            out[y * n + x] = Float(0.05 + 0.75 * phi(d / sigma))
        }
    }
    return out
}

/// MTF50 of a Gaussian blur of `sigma` pixels: √(ln 2 / 2π²) / sigma.
private func expected(_ sigma: Double) -> Double { (log(2) / (2 * Double.pi * Double.pi)).squareRoot() / sigma }

final class SlantedEdgeTests: XCTestCase {
    func testMeasuresAKnownBlur() {
        for sigma in [0.7, 1.0, 1.6] {
            let n = 64
            let window = edge(size: n, degrees: 5, sigma: sigma)
            let result = SlantedEdge.measure(window, width: n, height: n, x: 0, y: 0, size: n, vertical: true)
            XCTAssertTrue(result != nil, "an edge at sigma \(sigma)")
            if let result {
                XCTAssertTrue(abs(result.mtf50 - expected(sigma)) < 0.012, "sigma \(sigma): \(result.mtf50) vs \(expected(sigma))")
                XCTAssertTrue(abs(result.angle - 5) < 0.2)
                XCTAssertTrue(result.vertical)
            }
        }
    }

    func testSharperEdgeScoresHigher() {
        let n = 64
        let sharp = SlantedEdge.measure(edge(size: n, degrees: 4, sigma: 0.8), width: n, height: n, x: 0, y: 0, size: n, vertical: true)
        let soft = SlantedEdge.measure(edge(size: n, degrees: 4, sigma: 2.0), width: n, height: n, x: 0, y: 0, size: n, vertical: true)
        XCTAssertTrue((sharp?.mtf50 ?? 0) > (soft?.mtf50 ?? 1) * 2)
    }

    func testEdgeRunningAcrossAndDarkToLight() {
        let n = 64
        let across = edge(size: n, degrees: -6, sigma: 1, vertical: false, low: 0.8, high: 0.05)
        XCTAssertNil(SlantedEdge.measure(across, width: n, height: n, x: 0, y: 0, size: n, vertical: true))
        let result = SlantedEdge.measure(across, width: n, height: n, x: 0, y: 0, size: n, vertical: false)
        XCTAssertTrue(abs((result?.mtf50 ?? 0) - expected(1)) < 0.012)
        XCTAssertFalse(result?.vertical ?? true)
    }

    func testRejectsStraightTwoEdgedAndFlatWindows() {
        let n = 64
        // Exactly upright: too little lean to sample finely.
        XCTAssertNil(SlantedEdge.measure(edge(size: n, degrees: 0, sigma: 1), width: n, height: n, x: 0, y: 0, size: n, vertical: true))
        // A dark bar: two edges in one window.
        var bar = [Float](repeating: 0.8, count: n * n)
        for y in 0..<n { for x in 0..<n where x > 24 + y / 12 && x < 40 + y / 12 { bar[y * n + x] = 0.05 } }
        XCTAssertNil(SlantedEdge.measure(bar, width: n, height: n, x: 0, y: 0, size: n, vertical: true))
        let flat = [Float](repeating: 0.5, count: n * n)
        XCTAssertNil(SlantedEdge.measure(flat, width: n, height: n, x: 0, y: 0, size: n, vertical: true))
        // A window that doesn't fit inside the picture.
        XCTAssertNil(SlantedEdge.measure(flat, width: n, height: n, x: 10, y: 0, size: n, vertical: true))
    }

    func testFindsBothEdgesOfATurnedSquare() {
        let width = 300, height = 300
        let picture = square(width: width, height: height, side: 150, degrees: 5, sigma: 1)
        let found = SlantedEdge.bestEdges(picture, width: width, height: height, size: 64)
        XCTAssertTrue(found.vertical != nil)
        XCTAssertTrue(found.horizontal != nil)
        XCTAssertTrue(abs((found.vertical?.mtf50 ?? 0) - expected(1)) < 0.015)
        XCTAssertTrue(abs((found.horizontal?.mtf50 ?? 0) - expected(1)) < 0.015)
        let empty = SlantedEdge.bestEdges([Float](repeating: 0.4, count: 100 * 100), width: 100, height: 100, size: 64)
        XCTAssertNil(empty.vertical)
        XCTAssertNil(empty.horizontal)
    }

    func testLinearLuma() {
        let rgba: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 255, 128, 128, 128, 255]
        let luma = SlantedEdge.linearLuma(rgba: rgba, width: 3, height: 1)
        XCTAssertTrue(abs(luma[0] - 1) < 0.001)
        XCTAssertEqual(luma[1], 0)
        XCTAssertTrue(abs(luma[2] - 0.2158) < 0.002)
    }

    func testZonesAndFalloff() {
        XCTAssertEqual(LensZone.allCases.count, 9)
        XCTAssertEqual(LensZone.allCases.filter { $0.ring == .corner }.count, 4)
        XCTAssertEqual(LensZone.allCases.filter { $0.ring == .middle }.count, 4)
        XCTAssertEqual(LensZone.falloff(centre: 0.4, value: 0.2), -1)
        XCTAssertEqual(LensZone.falloff(centre: 0.4, value: 0.4), 0)
        XCTAssertNil(LensZone.falloff(centre: 0, value: 0.2))
    }

    func testFocusStackPlan() {
        XCTAssertEqual(FocusStackPlan.moves(0), [])
        XCTAssertEqual(FocusStackPlan.moves(5), [5])
        XCTAssertEqual(FocusStackPlan.moves(16), [6, 5, 5])
        XCTAssertEqual(FocusStackPlan.moves(8), [4, 4])
        XCTAssertEqual(FocusStackPlan.moves(-15), [-5, -5, -5])
        XCTAssertEqual(FocusStackPlan.moves(7), [7])
        XCTAssertEqual(FocusStackPlan.moves(-14), [-7, -7])
        XCTAssertEqual(FocusStackPlan.shots(range: 30, step: 3), 11)
        XCTAssertEqual(FocusStackPlan.shots(range: -31, step: 3), 12)
        XCTAssertEqual(FocusStackPlan.shots(range: 2, step: 5), 2)
        XCTAssertEqual(FocusStackPlan.shots(range: 10, step: 0), 1)
    }

    func testFocusStackGapsUseTheSameCommands() {
        XCTAssertEqual(FocusStackPlan.shotStep(3, sign: 1), [3])
        XCTAssertEqual(FocusStackPlan.shotStep(3, sign: -1), [-3])
        XCTAssertEqual(FocusStackPlan.shotStep(10, sign: -1), [-5, -5])
        XCTAssertEqual(FocusStackPlan.shotStep(0, sign: 1), [])
        // Take-up: against the series first, then with it, ending the way it runs.
        XCTAssertEqual(FocusStackPlan.takeUp(3, sign: 1), [-3, 3])
        XCTAssertEqual(FocusStackPlan.takeUp(4, sign: -1), [4, -4])
        // Going back repeats each gap's own commands, not one long move.
        XCTAssertEqual(FocusStackPlan.back(3, sign: 1, gaps: 3), [-3, -3, -3])
        XCTAssertEqual(FocusStackPlan.back(9, sign: -1, gaps: 2), [5, 4, 5, 4])
        XCTAssertEqual(FocusStackPlan.back(3, sign: 1, gaps: 0), [])
    }

    func testFocusGapCheckVerdicts() {
        let held = FocusGapCheck(beforeMove: 10, afterMove: 7, afterShot: 7.2)
        XCTAssertTrue(held.moveShowed)
        XCTAssertFalse(held.cameBack)
        let back = FocusGapCheck(beforeMove: 10, afterMove: 7, afterShot: 9.8)
        XCTAssertTrue(back.cameBack)
        let still = FocusGapCheck(beforeMove: 10, afterMove: 10.05, afterShot: 9.98)
        // A real KP gap: 5.24 to 5.00, the same after the shot.
        XCTAssertFalse(FocusGapCheck(beforeMove: 5.24, afterMove: 5.00, afterShot: 5.01).cameBack)
        XCTAssertTrue(FocusGapCheck(beforeMove: 5.24, afterMove: 5.00, afterShot: 5.01).moveShowed)
        XCTAssertFalse(still.moveShowed)
        XCTAssertFalse(still.cameBack)
        XCTAssertEqual(FocusGapCheck.verdict([held, held, held]), .held)
        XCTAssertEqual(FocusGapCheck.verdict([back, back, held]), .cameBack)
        XCTAssertEqual(FocusGapCheck.verdict([still, still, still, still]), .noVisibleMove)
        XCTAssertEqual(FocusGapCheck.verdict([held]), .unclear)
    }

    func testMeasuresAnUnderexposedEdge() {
        // Five stops under: paper at 0.025 and the squares at 0.0016.
        let n = 64
        let dark = edge(size: n, degrees: 5, sigma: 1, low: 0.05 / 32, high: 0.8 / 32)
        let result = SlantedEdge.measure(dark, width: n, height: n, x: 0, y: 0, size: n, vertical: true)
        XCTAssertTrue(abs((result?.mtf50 ?? 0) - expected(1)) < 0.012)
        // A faint ripple on bright paper is still not an edge.
        let faint = edge(size: n, degrees: 5, sigma: 1, low: 0.7, high: 0.8)
        XCTAssertNil(SlantedEdge.measure(faint, width: n, height: n, x: 0, y: 0, size: n, vertical: true))
    }

    func testMeasuresASharpEdgeThroughNoiseAndPaperTexture() {
        // A body with no anti-aliasing filter at its sharpest aperture: the
        // edge is under a pixel wide, and noise and paper grain show on the
        // white. Before 0.9.9 one noisy row out of 64 lost the whole edge.
        let n = 64
        for seed: UInt32 in 1...7 {
            let picture = noisy(edge(size: n, degrees: 5, sigma: 0.5), spread: 0.02, grain: 0.03, seed: seed)
            let result = SlantedEdge.measure(picture, width: n, height: n, x: 0, y: 0, size: n, vertical: true)
            XCTAssertTrue(result != nil, "a sharp noisy edge, seed \(seed)")
            if let result {
                XCTAssertTrue(abs(result.mtf50 - expected(0.5)) < 0.06, "seed \(seed): \(result.mtf50) vs \(expected(0.5))")
            }
        }
        // Noise on a blank window or on a two-edged bar still finds nothing.
        let flat = noisy([Float](repeating: 0.5, count: n * n), spread: 0.02, grain: 0.03, seed: 9)
        XCTAssertNil(SlantedEdge.measure(flat, width: n, height: n, x: 0, y: 0, size: n, vertical: true))
        var bar = [Float](repeating: 0.8, count: n * n)
        for y in 0..<n { for x in 0..<n where x > 24 + y / 12 && x < 40 + y / 12 { bar[y * n + x] = 0.05 } }
        XCTAssertNil(SlantedEdge.measure(noisy(bar, spread: 0.02, grain: 0.03, seed: 4), width: n, height: n, x: 0, y: 0, size: n, vertical: true))
    }

    func testMeasuresAnAliasedSharpEdge() {
        let n = 64
        let clean = aliased(edge(size: n, degrees: 5, sigma: 0.4), size: n)
        let result = SlantedEdge.measure(clean, width: n, height: n, x: 0, y: 0, size: n, vertical: true)
        XCTAssertTrue((result?.mtf50 ?? 0) > 0.25, "aliased: \(result?.mtf50 ?? 0)")
        let rough = noisy(aliased(edge(size: n, degrees: 5, sigma: 0.4), size: n), spread: 0.01, grain: 0.02, seed: 5)
        let roughResult = SlantedEdge.measure(rough, width: n, height: n, x: 0, y: 0, size: n, vertical: true)
        XCTAssertTrue((roughResult?.mtf50 ?? 0) > 0.24, "aliased and noisy: \(roughResult?.mtf50 ?? 0)")
    }

    func testMeasuresARaggedPrintedEdgeButNotABentOne() {
        let n = 64
        // Printer toner wanders up to about a pixel along the edge.
        let ragged = shifted(size: n, degrees: 5, sigma: 0.5) { y in
            0.5 * sin(Double(y) * 1.7) + 0.3 * sin(Double(y) * 0.53)
        }
        let result = SlantedEdge.measure(ragged, width: n, height: n, x: 0, y: 0, size: n, vertical: true)
        XCTAssertTrue((result?.mtf50 ?? 0) > 0.2, "ragged: \(result?.mtf50 ?? 0)")
        // An edge that curves by two pixels across the window isn't straight.
        let bent = shifted(size: n, degrees: 5, sigma: 0.8) { y in 2 * pow((Double(y) - 31.5) / 31.5, 2) }
        XCTAssertNil(SlantedEdge.measure(bent, width: n, height: n, x: 0, y: 0, size: n, vertical: true))
    }
}
