import Foundation
@testable import ImageKit

/// A colour negative made by hand: a grey ramp from clear film on the left
/// to the densest part on the right, over an orange base, with each dye
/// layer reaching a different density, as real film does.
private struct FakeNegative {
    static let base = RGBValue(r: 0.8, g: 0.45, b: 0.25)
    static let range: [Float] = [1.0, 1.2, 1.4]
    let width: Int
    let height: Int
    let pixels: [Float]

    init() {
        let width = 100, height = 10
        self.width = width
        self.height = height
        var values = [Float](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let p = Float(x) / Float(width - 1)
                let i = (y * width + x) * 3
                for c in 0..<3 {
                    values[i + c] = FakeNegative.base[c] * powf(10, -p * FakeNegative.range[c])
                }
            }
        }
        pixels = values
    }

    /// The three channels at column x.
    func pixel(_ x: Int) -> [Float] {
        let i = x * 3
        return [pixels[i], pixels[i + 1], pixels[i + 2]]
    }
}

private func near(_ a: Float, _ b: Float, _ tolerance: Float = 0.01) -> Bool {
    abs(a - b) <= tolerance
}

final class NegativeConversionTests: XCTestCase {
    func testBaseIsTheClearFilm() {
        let negative = FakeNegative()
        let base = NegativeConverter.estimateBase(negative.pixels, stride: 3)
        XCTAssertTrue(near(base.r, 0.8, 0.001))
        XCTAssertTrue(near(base.g, 0.45, 0.001))
        XCTAssertTrue(near(base.b, 0.25, 0.001))
    }

    func testLevelsSpanEachChannel() {
        let negative = FakeNegative()
        let levels = NegativeConverter.levels(negative.pixels, stride: 3, base: FakeNegative.base)
        for c in 0..<3 {
            XCTAssertTrue(near(levels.low[c], 0, 0.005))
            XCTAssertTrue(near(levels.high[c], FakeNegative.range[c], 0.01))
        }
    }

    func testClearFilmBecomesBlackAndDenseBecomesWhite() {
        let negative = FakeNegative()
        let levels = NegativeConverter.levels(negative.pixels, stride: 3, base: FakeNegative.base)
        let recipe = NegativeConverter.Recipe(base: FakeNegative.base, levels: levels, kind: .colour,
                                              adjustments: NegativeAdjustments())
        let out = NegativeConverter.convert(negative.pixels, stride: 3, recipe: recipe)
        XCTAssertEqual(out.count, negative.pixels.count)
        for c in 0..<3 {
            XCTAssertTrue(near(out[c], 0))
            XCTAssertTrue(near(out[(negative.width - 1) * 3 + c], 1))
        }
        // Brighter all the way along the ramp.
        var previous: Float = -1
        for x in 0..<negative.width {
            XCTAssertTrue(out[x * 3 + 1] > previous)
            previous = out[x * 3 + 1]
        }
    }

    func testGreyComesOutGreyWithoutTheOrangeCast() {
        let negative = FakeNegative()
        let levels = NegativeConverter.levels(negative.pixels, stride: 3, base: FakeNegative.base)
        let recipe = NegativeConverter.Recipe(base: FakeNegative.base, levels: levels, kind: .colour,
                                              adjustments: NegativeAdjustments())
        let middle = negative.pixel(50)
        let (r, g, b) = recipe.apply(middle[0], middle[1], middle[2])
        XCTAssertTrue(near(r, g))
        XCTAssertTrue(near(g, b))
        XCTAssertTrue(near(g, 50.0 / 99.0, 0.02))
    }

    func testBlackAndWhiteGivesEqualChannels() {
        let negative = FakeNegative()
        let levels = NegativeConverter.levels(negative.pixels, stride: 3, base: FakeNegative.base)
        let recipe = NegativeConverter.Recipe(base: FakeNegative.base, levels: levels, kind: .blackAndWhite,
                                              adjustments: NegativeAdjustments(warmth: 1))
        let out = NegativeConverter.convert(negative.pixels, stride: 3, recipe: recipe)
        for x in stride(from: 0, to: negative.width, by: 7) {
            XCTAssertEqual(out[x * 3], out[x * 3 + 1])
            XCTAssertEqual(out[x * 3 + 1], out[x * 3 + 2])
        }
    }

    func testAdjustmentsMoveTheMiddle() {
        let negative = FakeNegative()
        let levels = NegativeConverter.levels(negative.pixels, stride: 3, base: FakeNegative.base)
        let middle = negative.pixel(50)
        func convert(_ adjustments: NegativeAdjustments) -> (Float, Float, Float) {
            let recipe = NegativeConverter.Recipe(base: FakeNegative.base, levels: levels, kind: .colour, adjustments: adjustments)
            return recipe.apply(middle[0], middle[1], middle[2])
        }
        let plain = convert(NegativeAdjustments())
        let brighter = convert(NegativeAdjustments(brightness: 1))
        let darker = convert(NegativeAdjustments(brightness: -1))
        XCTAssertTrue(brighter.1 > plain.1 + 0.05)
        XCTAssertTrue(darker.1 < plain.1 - 0.05)
        let warmer = convert(NegativeAdjustments(warmth: 1))
        XCTAssertTrue(warmer.0 > warmer.2 + 0.05)
        let quarter = negative.pixel(25)
        let flat = NegativeConverter.Recipe(base: FakeNegative.base, levels: levels, kind: .colour,
                                            adjustments: NegativeAdjustments(contrast: 1))
        // More contrast pushes a dark grey darker.
        XCTAssertTrue(flat.apply(quarter[0], quarter[1], quarter[2]).1
                      < NegativeConverter.Recipe(base: FakeNegative.base, levels: levels, kind: .colour,
                                                 adjustments: NegativeAdjustments()).apply(quarter[0], quarter[1], quarter[2]).1)
    }

    func testSampledBaseIsTheAverageAroundThePoint() {
        let negative = FakeNegative()
        let sampled = NegativeConverter.sampleBase(negative.pixels, stride: 3, width: negative.width, height: negative.height,
                                                   x: 0, y: 5, radius: 0)
        XCTAssertTrue(sampled != nil)
        if let sampled {
            XCTAssertTrue(near(sampled.r, 0.8, 0.0001))
            XCTAssertTrue(near(sampled.b, 0.25, 0.0001))
        }
        // A wider square takes in darker film to the right, so it averages lower.
        let wide = NegativeConverter.sampleBase(negative.pixels, stride: 3, width: negative.width, height: negative.height,
                                                x: 0, y: 5, radius: 4)
        XCTAssertTrue((wide?.r ?? 1) < 0.8)
        XCTAssertNil(NegativeConverter.sampleBase([], stride: 3, width: 10, height: 10, x: 0, y: 0))
    }

    func testFourValuesPerPixelWork() {
        let negative = FakeNegative()
        var rgba = [Float]()
        for i in 0..<(negative.width * negative.height) {
            rgba.append(contentsOf: [negative.pixels[i * 3], negative.pixels[i * 3 + 1], negative.pixels[i * 3 + 2], 1])
        }
        let base3 = NegativeConverter.estimateBase(negative.pixels, stride: 3)
        let base4 = NegativeConverter.estimateBase(rgba, stride: 4)
        XCTAssertEqual(base3, base4)
        let levels = NegativeConverter.levels(rgba, stride: 4, base: base4)
        let recipe = NegativeConverter.Recipe(base: base4, levels: levels, kind: .colour, adjustments: NegativeAdjustments())
        XCTAssertEqual(NegativeConverter.convert(rgba, stride: 4, recipe: recipe),
                       NegativeConverter.convert(negative.pixels, stride: 3, recipe: recipe))
    }

    func testEmptyAndBlackInputDoNotCrash() {
        let base = NegativeConverter.estimateBase([], stride: 3)
        XCTAssertEqual(base, RGBValue(r: 1, g: 1, b: 1))
        let black = [Float](repeating: 0, count: 30)
        let levels = NegativeConverter.levels(black, stride: 3, base: NegativeConverter.estimateBase(black, stride: 3))
        let recipe = NegativeConverter.Recipe(base: RGBValue(r: 0, g: 0, b: 0), levels: levels, kind: .colour,
                                              adjustments: NegativeAdjustments())
        let out = NegativeConverter.convert(black, stride: 3, recipe: recipe)
        XCTAssertFalse(out.contains { $0.isNaN || $0 < 0 || $0 > 1 })
    }

    func testSRGBToLinear() {
        XCTAssertEqual(NegativeConverter.linearFromSRGB(0), 0)
        XCTAssertTrue(near(NegativeConverter.linearFromSRGB(1), 1, 0.0001))
        XCTAssertTrue(near(NegativeConverter.linearFromSRGB(0.5), 0.214, 0.001))
    }

    func testHotPixelBands() {
        let pixels = [HotPixel(x: 1, y: 1, level: 255), HotPixel(x: 2, y: 2, level: 200),
                      HotPixel(x: 3, y: 3, level: 150), HotPixel(x: 4, y: 4, level: 99), HotPixel(x: 5, y: 5, level: 41)]
        let bands = HotPixelBands(pixels)
        XCTAssertEqual(bands.bright, 2)
        XCTAssertEqual(bands.middle, 1)
        XCTAssertEqual(bands.faint, 2)
    }
}
