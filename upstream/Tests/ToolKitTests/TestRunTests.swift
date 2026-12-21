import Foundation
import ImageKit
import ToolKit

final class TestRunTests: XCTestCase {
    private func tempStore() -> (TestRunStore, URL) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TestRunTests-\(UUID().uuidString)", isDirectory: true)
        return (TestRunStore(folder: folder), folder)
    }

    func testEachTestsRunsAreSavedApartNewestFirst() throws {
        let (store, folder) = tempStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let gear = RunGear(model: "PENTAX K-1", bodyID: "body-a", lens: "smc PENTAX-FA 50mm F1.4", focalLength: 50)
        let older = FineTuneRun(fileStem: "20261201-100000", date: Date(timeIntervalSince1970: 1_800_000_000), gear: gear,
                                settings: [.init(value: 4, scores: [9, 10]), .init(value: 0, scores: [12, 12.5])],
                                shotsPerValue: 2, defocusFirst: true)
        var newer = older
        newer.fileStem = "20261215-100000"
        newer.date = Date(timeIntervalSince1970: 1_801_000_000)
        try store.save(older)
        try store.save(newer)
        let star = StarFocusRun(fileStem: "20261215-220000", date: Date(timeIntervalSince1970: 1_801_000_000), gear: gear,
                                exposure: "10 s", iso: 3200, stepSize: 2, plannedShots: 3,
                                points: [.init(position: -2, hfr: 3, stars: 20), .init(position: 0, hfr: 2, stars: 22),
                                         .init(position: 2, hfr: 3, stars: 21)])
        try store.save(star)
        let loaded = store.load(FineTuneRun.self)
        XCTAssertEqual(loaded.map(\.fileStem), ["20261215-100000", "20261201-100000"])
        XCTAssertEqual(loaded.first, newer)
        XCTAssertEqual(loaded.first?.settings.map(\.value), [0, 4])
        XCTAssertEqual(store.load(StarFocusRun.self), [star])
        XCTAssertEqual(store.load(LensTestRun.self).count, 0)
        // Saving the same run again replaces it.
        try store.save(newer)
        XCTAssertEqual(store.load(FineTuneRun.self).count, 2)
    }

    func testBestFromTheSavedNumbers() {
        let gear = RunGear(model: "PENTAX KP")
        let run = FineTuneRun(fileStem: "a", date: Date(), gear: gear,
                              settings: [.init(value: -4, scores: [10]), .init(value: 0, scores: [14]),
                                         .init(value: 4, scores: [11])],
                              shotsPerValue: 1, defocusFirst: false)
        XCTAssertEqual(run.best?.value, 0)
        let sweep = StarFocusRun(fileStem: "b", date: Date(), gear: gear, exposure: nil, iso: nil, stepSize: 2,
                                 plannedShots: 5,
                                 points: [.init(position: -4, hfr: 5, stars: 9), .init(position: -2, hfr: 3, stars: 9),
                                          .init(position: 0, hfr: 2, stars: 9), .init(position: 2, hfr: 3, stars: 9),
                                          .init(position: 4, hfr: 5, stars: 9)])
        XCTAssertEqual(sweep.best?.atEdge, false)
        XCTAssertEqual(sweep.best.map { abs($0.position) < 0.01 }, true)
    }

    func testSameLensNeedsTheSameNameAndFocalLength() {
        let a = RunGear(model: "PENTAX K-1", lens: "HD PENTAX-D FA 24-70mm F2.8", focalLength: 24)
        XCTAssertTrue(a.sameLens(as: RunGear(model: "PENTAX K-1", lens: "HD PENTAX-D FA 24-70mm F2.8", focalLength: 24.2)))
        XCTAssertFalse(a.sameLens(as: RunGear(model: "PENTAX K-1", lens: "HD PENTAX-D FA 24-70mm F2.8", focalLength: 70)))
        XCTAssertFalse(a.sameLens(as: RunGear(model: "PENTAX K-1", lens: nil, focalLength: 24)))
        XCTAssertTrue(RunGear(model: "PENTAX KP").sameLens(as: RunGear(model: "PENTAX KP")))
    }
}
