import Foundation
@testable import ImageKit

final class LensTestReportTests: XCTestCase {
    func testMeasuredShotLogsEachRing() {
        let report = LensTestReport(name: "IMGP0001.DNG", aperture: "f/5.6", seconds: 3.24,
                                    centre: 1450.4, middle: 1302.6, corner: 1019.5, found: 9)
        XCTAssertEqual(report.logLine,
                       "Lens test measured IMGP0001.DNG (f/5.6) in 3.2 s: centre 1450, middle 1303, corners 1020 lp/ph, clean edges in 9 of 9 places")
        XCTAssertNil(report.note)
    }

    func testMissingPlacesAreNamed() {
        let report = LensTestReport(name: "IMGP0002.PEF", aperture: nil, seconds: 2,
                                    centre: 1200, middle: 1100, corner: nil, found: 5,
                                    unreadable: [.topLeft], noEdge: [.topRight, .bottomLeft, .bottomRight])
        XCTAssertEqual(report.logLine,
                       "Lens test measured IMGP0002.PEF in 2.0 s: centre 1200, middle 1100, corners none lp/ph, clean edges in 5 of 9 places; no clean edge at the top right corner, bottom left corner, bottom right corner; pixels unreadable at the top left corner")
        XCTAssertEqual(report.note, "Couldn't read 1 of 9 places, no clean edge in 3 of 9 places")
    }

    func testFailureAndPixelShiftAreSaid() {
        let report = LensTestReport(name: "IMGP0003.DNG", aperture: "f/8", seconds: 1.04, pixelShift: true,
                                    failure: "Couldn't open it as a photo.")
        XCTAssertEqual(report.logLine,
                       "Lens test couldn't measure IMGP0003.DNG (f/8) after 1.0 s: Couldn't open it as a photo.; Pixel Shift file")
        XCTAssertEqual(report.note, "Pixel Shift file. Couldn't open it as a photo.")
        let measured = LensTestReport(name: "IMGP0004.DNG", aperture: "f/11", seconds: 4, centre: 900, found: 9, pixelShift: true)
        XCTAssertEqual(measured.note, "Pixel Shift file")
        XCTAssertTrue(measured.logLine.hasSuffix("; Pixel Shift file"))
    }

    func testEveryZoneHasATitle() {
        XCTAssertEqual(Set(LensZone.allCases.map { $0.title }).count, LensZone.allCases.count)
        XCTAssertEqual(LensZone.centre.title, "centre")
    }

    func testDarkPaperIsCalledUnderexposed() {
        let dark = LensTestReport(name: "IMGP0005.DNG", aperture: "f/16", seconds: 2, found: 0,
                                  noEdge: LensZone.allCases, paper: 0.034)
        XCTAssertTrue(dark.isTooDark)
        XCTAssertEqual(dark.note, "Underexposed: the white paper is at 3% brightness, no clean edge in 9 of 9 places")
        XCTAssertTrue(dark.logLine.hasSuffix("; white paper at 3% brightness, underexposed"))
        let fine = LensTestReport(name: "IMGP0006.DNG", aperture: "f/4", seconds: 2, centre: 1500, found: 9, paper: 0.62)
        XCTAssertFalse(fine.isTooDark)
        XCTAssertNil(fine.note)
        XCTAssertTrue(fine.logLine.hasSuffix("; white paper at 62% brightness"))
    }

    func testShutterFollowsTheAperture() {
        XCTAssertTrue(abs(ExposureMatch.stops(from: 2.8, to: 5.6) - 2) < 0.001)
        let choices = [1.0 / 125, 1.0 / 60, 1.0 / 30, 1.0 / 15, 1.0 / 8, 1.0 / 4, 0.5, 1, 2, 0]
        let f4 = ExposureMatch.shutter(start: 1.0 / 125, stops: ExposureMatch.stops(from: 2.8, to: 4), choices: choices)
        XCTAssertEqual(f4?.index, 1)
        let f22 = ExposureMatch.shutter(start: 1.0 / 125, stops: ExposureMatch.stops(from: 2.8, to: 22), choices: choices)
        XCTAssertEqual(f22?.index, 6)
        XCTAssertTrue(abs(f22?.offBy ?? 9) < 0.2)
        // Past the slowest speed offered, the nearest is taken and the gap reported.
        let short = ExposureMatch.shutter(start: 1.0 / 125, stops: 6, choices: [1.0 / 125, 1.0 / 30])
        XCTAssertEqual(short?.index, 1)
        XCTAssertTrue((short?.offBy ?? 0) < -3)
        XCTAssertNil(ExposureMatch.shutter(start: 0, stops: 1, choices: choices))
    }

    func testHighISOIsNoted() {
        let high = LensTestReport(name: "IMGP0007.DNG", aperture: "f/8", seconds: 2, centre: 1400, found: 9, iso: 1600)
        XCTAssertTrue(high.isHighISO)
        XCTAssertEqual(high.note, "ISO 1600: noise can hide edges, so use ISO 100 to 400 and a longer shutter")
        XCTAssertTrue(high.logLine.hasSuffix("; ISO 1600, high for a lens test"))
        let low = LensTestReport(name: "IMGP0008.DNG", aperture: "f/8", seconds: 2, centre: 1400, found: 9, iso: 400)
        XCTAssertFalse(low.isHighISO)
        XCTAssertNil(low.note)
        XCTAssertFalse(low.logLine.contains("ISO"))
        XCTAssertFalse(LensTestReport(name: "IMGP0009.DNG", aperture: nil, seconds: 1).isHighISO)
    }
}
