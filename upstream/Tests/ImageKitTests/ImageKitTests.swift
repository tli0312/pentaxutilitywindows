import Foundation
@testable import ImageKit

final class ImageFormatsTests: XCTestCase {
    func testPentaxAndCommonFormatsAreCandidates() {
        for name in ["IMGP0001.PEF", "IMGP0001.DNG", "IMGP0001.JPG", "a.jpeg", "b.heic", "c.tif"] {
            XCTAssertTrue(ImageFormats.isCandidate(URL(fileURLWithPath: "/tmp/\(name)")), name)
        }
    }

    func testHiddenMetadataAndOtherFilesAreSkipped() {
        for name in ["._IMGP0001.JPG", ".IMGP0001.JPG", "notes.txt", "IMGP0001.JPG.part", "IMGP0001"] {
            XCTAssertFalse(ImageFormats.isCandidate(URL(fileURLWithPath: "/tmp/\(name)")), name)
        }
    }

    func testRawDetection() {
        XCTAssertTrue(ImageFormats.isRaw(URL(fileURLWithPath: "/x/IMGP1.PEF")))
        XCTAssertFalse(ImageFormats.isRaw(URL(fileURLWithPath: "/x/IMGP1.JPG")))
    }

    func testHiddenSubfoldersAreSkipped() {
        let folder = URL(fileURLWithPath: "/Users/me/Pictures/Temp")
        XCTAssertTrue(ImageFormats.isVisible(URL(fileURLWithPath: "/Users/me/Pictures/Temp/a.jpg"), inside: folder))
        XCTAssertTrue(ImageFormats.isVisible(URL(fileURLWithPath: "/Users/me/Pictures/Temp/day1/a.jpg"), inside: folder))
        XCTAssertFalse(ImageFormats.isVisible(URL(fileURLWithPath: "/Users/me/Pictures/Temp/.cache/a.jpg"), inside: folder))
        XCTAssertFalse(ImageFormats.isVisible(URL(fileURLWithPath: "/Users/me/Pictures/Other/a.jpg"), inside: folder))
    }
}

final class SessionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/shoot/\(name)") }

    func testShotsAreOrderedByArrival() {
        var session = Session()
        session.upsert(url("IMGP0002.JPG"), arrival: t0.addingTimeInterval(2))
        session.upsert(url("IMGP0001.JPG"), arrival: t0.addingTimeInterval(1))
        let result = session.upsert(url("IMGP0003.JPG"), arrival: t0.addingTimeInterval(3))
        XCTAssertEqual(session.shots.map { $0.files[0].url.lastPathComponent }, ["IMGP0001.JPG", "IMGP0002.JPG", "IMGP0003.JPG"])
        XCTAssertEqual(result.index, 2)
        XCTAssertTrue(result.isNewShot)
    }

    func testRawAndJpegPairBecomeOneShot() {
        var session = Session()
        XCTAssertTrue(session.upsert(url("IMGP0042.JPG"), arrival: t0).isNewShot)
        XCTAssertFalse(session.upsert(url("IMGP0042.PEF"), arrival: t0.addingTimeInterval(1)).isNewShot)
        XCTAssertEqual(session.count, 1)
        let shot = session.shots[0]
        XCTAssertEqual(shot.displayFile(preferring: .jpeg)?.lastPathComponent, "IMGP0042.JPG")
        XCTAssertEqual(shot.displayFile(preferring: .raw)?.lastPathComponent, "IMGP0042.PEF")
        XCTAssertEqual(shot.displayName(preferring: .jpeg), "IMGP0042.JPG + PEF")
    }

    func testRawOnlyShotShowsRawEvenWhenJpegPreferred() {
        var session = Session()
        session.upsert(url("IMGP0050.PEF"), arrival: t0)
        XCTAssertEqual(session.shots[0].displayFile(preferring: .jpeg)?.lastPathComponent, "IMGP0050.PEF")
    }

    func testRewriteKeepsPlaceInSession() {
        var session = Session()
        session.upsert(url("A.JPG"), arrival: t0)
        session.upsert(url("B.JPG"), arrival: t0.addingTimeInterval(1))
        let result = session.upsert(url("A.JPG"), arrival: t0.addingTimeInterval(5))
        XCTAssertFalse(result.isNewShot)
        XCTAssertEqual(result.index, 0)
        XCTAssertEqual(session.count, 2)
    }

    func testRemovingOneHalfOfPairKeepsShot() {
        var session = Session()
        session.upsert(url("IMGP0042.JPG"), arrival: t0)
        session.upsert(url("IMGP0042.PEF"), arrival: t0)
        XCTAssertTrue(session.remove(url("IMGP0042.JPG")))
        XCTAssertEqual(session.count, 1)
        XCTAssertTrue(session.remove(url("IMGP0042.PEF")))
        XCTAssertTrue(session.isEmpty)
        XCTAssertFalse(session.remove(url("IMGP0042.PEF")))
    }

    func testReplaceAllGroupsAndSorts() {
        var session = Session()
        session.replaceAll(with: [
            (url: url("B.PEF"), arrival: t0.addingTimeInterval(2)),
            (url: url("A.JPG"), arrival: t0),
            (url: url("B.JPG"), arrival: t0.addingTimeInterval(2)),
        ])
        XCTAssertEqual(session.count, 2)
        XCTAssertEqual(session.shots[1].files.count, 2)
        XCTAssertTrue(session.contains(path: "/shoot/B.PEF"))
        XCTAssertFalse(session.contains(path: "/shoot/C.PEF"))
    }
}

final class StabilityTrackerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func snap(_ size: Int64, _ second: Double) -> FileSnapshot {
        FileSnapshot(size: size, modified: Date(timeIntervalSince1970: 1_000 + second))
    }

    func testGrowingFileWaitsThenBecomesReady() {
        var tracker = StabilityTracker(quietPeriod: 0.6)
        tracker.track("/a.jpg", now: t0)
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(100, 0), now: t0.addingTimeInterval(0.2)), .waiting)
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(5000, 1), now: t0.addingTimeInterval(0.4)), .waiting)
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(5000, 1), now: t0.addingTimeInterval(0.8)), .waiting)
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(5000, 1), now: t0.addingTimeInterval(1.1)), .ready)
        XCTAssertTrue(tracker.isIdle)
    }

    func testEmptyFileNeverReady() {
        var tracker = StabilityTracker(quietPeriod: 0.6, giveUpAfter: 10)
        tracker.track("/a.jpg", now: t0)
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(0, 0), now: t0), .waiting)
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(0, 0), now: t0.addingTimeInterval(5)), .waiting)
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(0, 0), now: t0.addingTimeInterval(11)), .abandoned)
    }

    func testVanishedFileIsGone() {
        var tracker = StabilityTracker()
        tracker.track("/a.tmp.jpg", now: t0)
        XCTAssertEqual(tracker.observe("/a.tmp.jpg", snapshot: nil, now: t0), .gone)
        XCTAssertFalse(tracker.isTracking("/a.tmp.jpg"))
    }

    func testTrackingTwiceDoesNotRestartTheClock() {
        var tracker = StabilityTracker(quietPeriod: 0.6)
        tracker.track("/a.jpg", now: t0)
        _ = tracker.observe("/a.jpg", snapshot: snap(10, 0), now: t0)
        tracker.track("/a.jpg", now: t0.addingTimeInterval(0.5))
        XCTAssertEqual(tracker.observe("/a.jpg", snapshot: snap(10, 0), now: t0.addingTimeInterval(0.7)), .ready)
    }
}

final class LaunchOptionsTests: XCTestCase {
    func testFullscreenShStyleArguments() {
        let options = LaunchOptions.parse(["/Volumes/Shoot", "-w", "2"])
        XCTAssertEqual(options.folder, "/Volumes/Shoot")
        XCTAssertEqual(options.waitForNext, true)
    }

    func testLoopAndDisplay() {
        let options = LaunchOptions.parse(["-l", "--display", "2", "--windowed"])
        XCTAssertEqual(options.waitForNext, false)
        XCTAssertEqual(options.displayIndex, 2)
        XCTAssertEqual(options.fullScreen, false)
        XCTAssertNil(options.folder)
    }

    func testSystemArgumentsAreIgnored() {
        let options = LaunchOptions.parse(["-NSDocumentRevisionsDebugMode", "YES", "-psn_0_12345"])
        XCTAssertEqual(options, LaunchOptions())
    }

    func testTildeIsExpanded() {
        let options = LaunchOptions.parse(["--folder", "~/Pictures/Temp"])
        XCTAssertEqual(options.folder, (NSHomeDirectory() as NSString).appendingPathComponent("Pictures/Temp"))
    }
}
