import Foundation
@testable import ImageKit

/// A dark sky with a little repeatable noise, `width` × `height`.
private func darkSky(_ w: Int, _ h: Int, level: Float = 0.05, noise: Double = 0.004, seed: UInt64 = 7) -> [Float] {
    var state = seed
    func uniform() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return (Double(state >> 11) + 0.5) / Double(UInt64(1) << 53)
    }
    var out = [Float](repeating: 0, count: w * h)
    for i in 0..<(w * h) {
        let u1 = uniform(), u2 = uniform()
        let normal = (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
        out[i] = level + Float(noise * normal)
    }
    return out
}

/// Adds a round Gaussian star of width `sigma` and peak `amplitude` at (x, y).
private func addStar(_ values: inout [Float], _ w: Int, _ h: Int, x: Double, y: Double, sigma: Double, amplitude: Double) {
    for j in 0..<h {
        for i in 0..<w {
            let dx = Double(i) - x, dy = Double(j) - y
            values[j * w + i] += Float(amplitude * exp(-(dx * dx + dy * dy) / (2 * sigma * sigma)))
        }
    }
}

/// Twelve stars in a 240 × 180 field.
private func starField(sigma: Double) -> [Float] {
    var values = darkSky(240, 180)
    for j in 0..<3 {
        for i in 0..<4 {
            addStar(&values, 240, 180, x: 30 + 60 * Double(i) + 0.3 * Double(i), y: 30 + 60 * Double(j) + 0.2 * Double(j),
                    sigma: sigma, amplitude: 0.3 + 0.05 * Double(i + j))
        }
    }
    return values
}

final class StarMeasureTests {
    func testGaussianStarsMeasureTheirSize() {
        for sigma in [1.5, 3.0] {
            let reading = StarMeasure.measure(starField(sigma: sigma), width: 240, height: 180)
            XCTAssertEqual(reading.stars.count, 12)
            let expected = sigma * (Double.pi / 2).squareRoot()
            let hfr = reading.hfr ?? 0
            XCTAssertTrue(abs(hfr - expected) < 0.1 * expected, "σ \(sigma): \(hfr), expected about \(expected)")
        }
    }

    func testSharperStarsGiveASmallerNumber() {
        let sharp = StarMeasure.measure(starField(sigma: 1.2), width: 240, height: 180).hfr ?? 99
        let soft = StarMeasure.measure(starField(sigma: 2.0), width: 240, height: 180).hfr ?? 0
        XCTAssertTrue(sharp < soft, "\(sharp) should be below \(soft)")
    }

    func testHotPixelAndEmptySkyGiveNoReading() {
        var hot = darkSky(64, 64)
        hot[30 * 64 + 30] = 1
        let reading = StarMeasure.measure(hot, width: 64, height: 64)
        XCTAssertEqual(reading.stars.count, 0)
        XCTAssertNil(reading.hfr)
        XCTAssertNil(StarMeasure.measure(darkSky(64, 64), width: 64, height: 64).hfr)
        XCTAssertNil(StarMeasure.measure([0.1, 0.2], width: 1, height: 2).hfr)
    }

    func testStarCutByTheEdgeIsSkipped() {
        var values = darkSky(80, 60)
        addStar(&values, 80, 60, x: 1.5, y: 30, sigma: 2, amplitude: 0.5)
        XCTAssertEqual(StarMeasure.measure(values, width: 80, height: 60).stars.count, 0)
    }

    func testClippedStarIsLeftOutWhenOthersAreMeasured() {
        var values = darkSky(240, 180)
        for (x, y) in [(40.0, 40.0), (120.0, 40.0), (200.0, 40.0), (40.0, 140.0)] {
            addStar(&values, 240, 180, x: x, y: y, sigma: 1.5, amplitude: 0.4)
        }
        addStar(&values, 240, 180, x: 160, y: 130, sigma: 4, amplitude: 3)
        let clipped = values.map { min($0, Float(1)) }
        let reading = StarMeasure.measure(clipped, width: 240, height: 180)
        XCTAssertEqual(reading.stars.count, 5)
        XCTAssertEqual(reading.stars.filter { $0.saturated }.count, 1)
        let hfr = reading.hfr ?? 0
        XCTAssertTrue(abs(hfr - 1.88) < 0.19, "\(hfr) should be about 1.88")
    }

    func testSweepIsCentredOnFocus() {
        XCTAssertEqual(FocusCurve.sweep(shots: 9, step: 2), [-8, -6, -4, -2, 0, 2, 4, 6, 8])
        XCTAssertEqual(FocusCurve.sweep(shots: 4, step: 3), [-3, 0, 3, 6])
        XCTAssertEqual(FocusCurve.sweep(shots: 0, step: 3), [])
    }

    func testBestFocusIsTheBottomOfTheCurve() {
        let positions = FocusCurve.sweep(shots: 9, step: 2)
        let parabola: [(position: Int, hfr: Double)] = positions.map { (p: Int) -> (position: Int, hfr: Double) in
            let d = Double(p - 1)
            return (position: p, hfr: 1.5 + 0.05 * d * d)
        }
        let best = FocusCurve.best(parabola)
        XCTAssertEqual(best?.atEdge, false)
        XCTAssertTrue(abs((best?.position ?? 99) - 1) < 0.05, "\(String(describing: best?.position)) should be 1")
        // A V-shaped curve, as real star sizes give, still lands close.
        let vee: [(position: Int, hfr: Double)] = positions.map { (p: Int) -> (position: Int, hfr: Double) in
            let d = Double(p - 3)
            return (position: p, hfr: (2.25 + 0.2 * d * d).squareRoot())
        }
        XCTAssertTrue(abs((FocusCurve.best(vee)?.position ?? 99) - 3) < 0.5)
        // Repeated shots at one position are averaged.
        let repeated: [(position: Int, hfr: Double)] = [(position: 0, hfr: 3.0), (position: 0, hfr: 2.0), (position: 2, hfr: 2.0), (position: -2, hfr: 2.0)]
        XCTAssertEqual(FocusCurve.best(repeated)?.position, -2)
        XCTAssertNil(FocusCurve.best([]))
    }

    func testBestAtTheEndOfTheRangeIsFlagged() {
        let falling: [(position: Int, hfr: Double)] = FocusCurve.sweep(shots: 7, step: 2).map { (p: Int) -> (position: Int, hfr: Double) in
            (position: p, hfr: 5.0 - 0.3 * Double(p))
        }
        let best = FocusCurve.best(falling)
        XCTAssertEqual(best?.atEdge, true)
        XCTAssertEqual(best?.position, 6)
    }

    func testBestNextToTheEndIsFlagged() {
        // Smallest at the second to last shot: found, but only one shot
        // shows the stars growing on that side.
        let positions = FocusCurve.sweep(shots: 9, step: 2)
        let near: [(position: Int, hfr: Double)] = positions.map { (p: Int) -> (position: Int, hfr: Double) in
            let d = Double(p - 6)
            return (position: p, hfr: 1.5 + 0.05 * d * d)
        }
        let best = FocusCurve.best(near)
        XCTAssertEqual(best?.atEdge, false)
        XCTAssertEqual(best?.nearEdge, true)
        XCTAssertTrue(abs((best?.position ?? 99) - 6) < 0.05)
        let low: [(position: Int, hfr: Double)] = positions.map { (p: Int) -> (position: Int, hfr: Double) in
            let d = Double(p + 6)
            return (position: p, hfr: 1.5 + 0.05 * d * d)
        }
        XCTAssertEqual(FocusCurve.best(low)?.nearEdge, true)
        let middle: [(position: Int, hfr: Double)] = positions.map { (p: Int) -> (position: Int, hfr: Double) in
            (position: p, hfr: 1.5 + 0.05 * Double(p * p))
        }
        XCTAssertEqual(FocusCurve.best(middle)?.nearEdge, false)
        XCTAssertEqual(FocusCurve.best(middle)?.atEdge, false)
    }

    func testTheMoveToBestFocusLandsOnIt() {
        // The second indoor K-1 sweep: centred on -1 after the first sweep,
        // 9 shots 4 steps apart, so it ran -17 to 15 and the smallest stars
        // were at 15, the last shot. Focus was already there.
        let plan = FocusCurve.sweep(shots: 9, step: 4).map { -1 + $0 }
        XCTAssertEqual(plan.first, -17)
        XCTAssertEqual(plan.last, 15)
        XCTAssertEqual(FocusCurve.returnMoves(from: 15, to: 15, backlash: 8), [])
        // Any target in the range: the commands sent add up to the move.
        for target in plan.first!...plan.last! {
            let moves = FocusCurve.returnMoves(from: 15, to: target, backlash: 8)
            let sent = moves.flatMap { FocusStackPlan.moves($0) }
            XCTAssertEqual(sent.reduce(0, +), target - 15, "to \(target)")
            XCTAssertTrue(sent.allSatisfy { $0 != 0 && abs($0) <= FocusStackPlan.maximumPerCommand })
            if target != 15 { XCTAssertTrue((sent.last ?? 0) > 0, "arrives the way the sweep ran") }
        }
    }

    func testLinearLuma() {
        XCTAssertEqual(StarMeasure.linearTable[0], 0)
        XCTAssertTrue(abs(StarMeasure.linearTable[255] - 1) < 1e-6)
        XCTAssertTrue(abs(StarMeasure.linearTable[128] - 0.2158) < 0.001)
        let rgba: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 255]
        let luma = StarMeasure.linearLuma(rgba: rgba, width: 2, height: 1)
        XCTAssertTrue(abs(luma[0] - 1) < 1e-4)
        XCTAssertEqual(luma[1], 0)
    }

    func testReturnToBestFocusArrivesTheWayTheSweepRan() {
        // The 15 December K-1 sweep: 9 shots 2 steps apart from -8 to +8,
        // best at +4. Back 8 against the sweep, then 4 with it, ending at +4.
        let sweep = FocusCurve.sweep(shots: 9, step: 2)
        XCTAssertEqual(sweep.first, -8)
        XCTAssertEqual(sweep.last, 8)
        let moves = FocusCurve.returnMoves(from: 8, to: 4, backlash: 4)
        XCTAssertEqual(moves, [-8, 4])
        XCTAssertEqual(8 + moves.reduce(0, +), 4)
        XCTAssertEqual(FocusCurve.returnMoves(from: 8, to: 8, backlash: 4), [])  // already there: no move (0.9.12)
        XCTAssertEqual(FocusCurve.returnMoves(from: 8, to: -10, backlash: 4), [-22, 4])
        XCTAssertEqual(FocusCurve.returnMoves(from: 8, to: 12, backlash: 4), [4])
        XCTAssertEqual(FocusCurve.returnMoves(from: 0, to: 4, backlash: 0), [4])
    }
}
