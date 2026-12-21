import Foundation
@testable import ImageKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func entry(_ hours: Double, _ source: HealthEntry.Source, model: String = "PENTAX KP",
                   shutter: Int? = nil, temperature: Int? = nil, firmware: String? = nil, battery: Int? = nil,
                   hot: Int? = nil, dust: Int? = nil, dark: Int? = nil, detail: String? = nil) -> HealthEntry {
    HealthEntry(id: "e\(hours)", date: start.addingTimeInterval(hours * 3600), model: model, source: source,
                shutterCount: shutter, temperature: temperature, firmware: firmware, batteryPercent: battery,
                hotPixels: hot, dustSpots: dust, darkDustSpots: dark, detail: detail)
}

final class HealthLogTests: XCTestCase {
    func testBodyKeyMatchesTheCameraAndPhotoNames() {
        XCTAssertEqual(HealthLog.bodyKey("PENTAX KP"), "KP")
        XCTAssertEqual(HealthLog.bodyKey("  pentax  KP "), "KP")
        XCTAssertEqual(HealthLog.bodyKey("RICOH PENTAX K-3 Mark III"), "K-3 MARK III")
        XCTAssertEqual(HealthLog.bodyKey("PENTAX K-1 Mark II"), "K-1 MARK II")
        XCTAssertTrue(HealthLog.bodyKey("PENTAX K-1") != HealthLog.bodyKey("PENTAX K-1 Mark II"))
        XCTAssertEqual(HealthLog.bodyKey("PENTAX"), "PENTAX")
        XCTAssertEqual(HealthLog.displayName("PENTAX  KP "), "PENTAX KP")
        XCTAssertEqual(HealthLog.displayName("   "), "Unknown camera")
    }

    func testBatteryPercentUsesTheStatedRange() {
        XCTAssertEqual(HealthLog.batteryPercent(current: 75, minimum: 0, maximum: 100), 75)
        XCTAssertEqual(HealthLog.batteryPercent(current: 2, minimum: 0, maximum: 4), 50)
        XCTAssertEqual(HealthLog.batteryPercent(current: 3, minimum: 1, maximum: 4), 67)
        XCTAssertEqual(HealthLog.batteryPercent(current: 120, minimum: 0, maximum: 100), 100)
        XCTAssertNil(HealthLog.batteryPercent(current: 5, minimum: 5, maximum: 5))
    }

    func testOnlyChangesOrOldEntriesAreAdded() {
        let first = entry(0, .connection, firmware: "1.30")
        XCTAssertTrue(HealthLog.shouldAdd(first, after: nil))
        XCTAssertFalse(HealthLog.shouldAdd(entry(1, .connection, firmware: "1.30"), after: first))
        XCTAssertTrue(HealthLog.shouldAdd(entry(1, .connection, firmware: "1.31"), after: first))
        XCTAssertTrue(HealthLog.shouldAdd(entry(7, .connection, firmware: "1.30"), after: first))
        let shot = entry(0, .photo, shutter: 41_000, temperature: 21)
        XCTAssertTrue(HealthLog.shouldAdd(entry(0.5, .photo, shutter: 41_020, temperature: 21), after: shot))
        XCTAssertFalse(HealthLog.shouldAdd(entry(0.5, .photo, shutter: 41_000, temperature: 21), after: shot))
        XCTAssertFalse(HealthLog.shouldAdd(entry(9, .photo), after: shot))
    }

    func testSummaryTakesTheNewestOfEachReading() {
        let entries = [
            entry(30, .dustCheck, dust: 4, dark: 1),
            entry(0, .connection, firmware: "1.30"),
            entry(1, .photo, shutter: 41_000, temperature: 19),
            entry(2, .hotPixelCheck, temperature: 35, hot: 12),
            entry(3, .cameraInfo, firmware: "1.30", battery: 80),
            entry(26, .photo, shutter: 41_350, temperature: 23),
            entry(27, .hotPixelCheck, temperature: 24, hot: 15),
            entry(28, .dustCheck, dust: 2, dark: 0),
        ]
        let s = HealthLog.summary(entries)
        XCTAssertEqual(s.shutterCount?.value, 41_350)
        XCTAssertEqual(s.firstShutterCount?.value, 41_000)
        XCTAssertEqual(s.shotsSinceFirst, 350)
        XCTAssertEqual(s.temperature?.value, 24)
        XCTAssertEqual(s.warmest?.value, 35)
        XCTAssertEqual(s.warmest?.source, .hotPixelCheck)
        XCTAssertEqual(s.firmware?.value, "1.30")
        XCTAssertEqual(s.batteryPercent?.value, 80)
        XCTAssertEqual(s.hotPixels?.value, 15)
        XCTAssertEqual(s.previousHotPixels?.value, 12)
        XCTAssertEqual(s.dustSpots?.value, 4)
        XCTAssertEqual(s.darkDustSpots, 1)
        XCTAssertEqual(s.previousDustSpots?.value, 2)
        XCTAssertNil(HealthLog.summary([entry(1, .photo, shutter: 5)]).shotsSinceFirst)
    }

    func testShotsSinceGoByTheCountWhenAnOlderPhotoIsAddedLater() {
        // A Hot Pixel Check, then a Dust Check, then a photo taken before both.
        let entries = [
            entry(0, .hotPixelCheck, model: "PENTAX K10D", shutter: 12_499, hot: 3),
            entry(0.2, .dustCheck, model: "PENTAX K10D", shutter: 12_500, dust: 5),
            entry(0.5, .photo, model: "PENTAX K10D", shutter: 12_497, temperature: 20),
        ]
        let s = HealthLog.summary(entries)
        XCTAssertEqual(s.shutterCount?.value, 12_500)
        XCTAssertEqual(s.shutterCount?.source, .dustCheck)
        XCTAssertEqual(s.firstShutterCount?.value, 12_497)
        XCTAssertEqual(s.shotsSinceFirst, 3)

        let two = HealthLog.summary(Array(entries[1...]))
        XCTAssertEqual(two.shotsSinceFirst, 3)
        let one = HealthLog.summary([entries[0], entries[1]])
        XCTAssertEqual(one.shotsSinceFirst, 1)
        XCTAssertNil(HealthLog.summary([entries[1], entry(1, .photo, model: "PENTAX K10D", shutter: 12_500)]).shotsSinceFirst)
    }

    func testOneShotIsSingular() {
        XCTAssertEqual(HealthLog.shots(1), "1 shot")
        XCTAssertEqual(HealthLog.shots(3), "3 shots")
        XCTAssertEqual(HealthLog.shots(0), "0 shots")
    }

    func testCSVIsOldestFirstWithBatteryHealthNamed() {
        let utc = TimeZone(identifier: "UTC")!
        let csv = HealthLog.csv([
            entry(2, .photo, model: "PENTAX  KP", shutter: 41_000, temperature: 21, detail: "IMGP0001, \"test\".PEF"),
            entry(0, .cameraInfo, firmware: "1.30", battery: 80),
        ], timeZone: utc)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], HealthLog.csvColumns.joined(separator: ","))
        XCTAssertEqual(lines[1], "2027-01-15 08:00:00,PENTAX KP,Camera Info,,,1.30,80,Not reported over USB,,,,")
        XCTAssertEqual(lines[2], "2027-01-15 10:00:00,PENTAX KP,Photo,41000,21,,,Not reported over USB,,,,\"IMGP0001, \"\"test\"\".PEF\"")
        XCTAssertTrue(csv.hasSuffix("\n"))
    }
}
