import Foundation
@testable import PTPKit

/// A series of shots with focus moves between them, as Star Focus Meter's
/// sweep sends them, on a fake K-1.
final class ShotSequenceTests: XCTestCase {
    private let saveFolder = URL(fileURLWithPath: "/tmp/pentaxutility-test/save", isDirectory: true)
    private let sideFolder = URL(fileURLWithPath: "/tmp/pentaxutility-test/side", isDirectory: true)

    private func makeEngine(_ cam: FakePentaxCamera, events: EventBox, grace: TimeInterval = 20) -> TetherEngine {
        TetherEngine(transport: cam, usbProductID: 0x0179,
                     config: EngineConfig(folder: saveFolder, blockSize: 256 * 1024, pollInterval: 0.01,
                                          sideShotFolder: sideFolder, shotGrace: grace),
                     writer: MemoryWriter(), log: { _ in }, emit: { events.add($0) })
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// The shot, download and focus commands the camera saw, in order.
    private func steps(_ cam: FakePentaxCamera) -> [String] {
        cam.lock.sync {
            cam.log.compactMap { (op: PTPOperation) -> String? in
                switch op.code {
                case PentaxOp.initiateCapture: return "shot"
                case PentaxOp.deleteTransferCandidate: return "saved"
                case PentaxOp.focusControl, PentaxOp.focusControlNew: return "focus"
                default: return nil
                }
            }
        }
    }

    func testRawPlusJpegShotArrivesAsAPair() async throws {
        let cam = FakePentaxCamera(fileSize: 100_000)
        cam.rawPlusJpeg = true
        let events = EventBox()
        let engine = makeEngine(cam, events: events)
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }

        await engine.enqueue(.sideShot(.starFocus, autofocus: false))
        await waitFor { events.sideShots(.starFocus).count >= 2 }
        let names = events.sideShots(.starFocus).map { $0.url.lastPathComponent }
        XCTAssertEqual(names, ["IMGP0001.JPG", "IMGP0001.DNG"])
        XCTAssertNil(events.photoSaved, "both halves are the tool's")

        await engine.stop()
        await task.value
    }

    func testFocusAndNextShotWaitForTheShotOnItsWay() async throws {
        // A K-1 in RAW+JPEG that stays busy while it holds a photo and takes
        // no photo for a shot command then. Before 0.9.10 a sweep moved focus
        // during the exposure and every other shot was lost.
        let cam = FakePentaxCamera(fileSize: 100_000)
        cam.rawPlusJpeg = true
        cam.busyWhileHolding = true
        cam.exposure = 0.3
        let events = EventBox()
        let engine = makeEngine(cam, events: events)
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }

        let started = Date()
        for i in 0..<3 {
            if i > 0 { await engine.enqueue(.focus(steps: 2)) }
            await engine.enqueue(.sideShot(.starFocus, autofocus: false))
        }
        await waitFor(10) { events.sideShots(.starFocus).count >= 6 }
        XCTAssertTrue(Date().timeIntervalSince(started) < 4, "no waiting out a busy camera")
        XCTAssertEqual(cam.photosTaken, 3)
        XCTAssertEqual(cam.capturesIgnored, 0)
        XCTAssertEqual(steps(cam), ["shot", "saved", "saved", "focus", "shot", "saved", "saved", "focus", "shot", "saved", "saved"])
        let names = events.sideShots(.starFocus).map { $0.url.lastPathComponent }
        XCTAssertEqual(names, ["IMGP0001.JPG", "IMGP0001.DNG", "IMGP0002.JPG", "IMGP0002.DNG", "IMGP0003.JPG", "IMGP0003.DNG"])
        XCTAssertNil(events.photoSaved)
        XCTAssertTrue(events.missed.isEmpty)

        await engine.stop()
        await task.value
    }

    func testAShotThatGivesNoPhotoIsReported() async throws {
        let cam = FakePentaxCamera(fileSize: 100_000)
        cam.skipCaptures = 1
        let events = EventBox()
        let engine = makeEngine(cam, events: events, grace: 0.3)
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }

        await engine.enqueue(.sideShot(.starFocus, autofocus: false))
        await waitFor { !events.missed.isEmpty }
        XCTAssertEqual(events.missed.count, 1)
        XCTAssertEqual(events.missed.first ?? nil, .starFocus)
        XCTAssertTrue(events.sideShots(.starFocus).isEmpty)

        // Asked again, it comes.
        await engine.enqueue(.sideShot(.starFocus, autofocus: false))
        await waitFor { !events.sideShots(.starFocus).isEmpty }
        XCTAssertEqual(events.sideShots(.starFocus).count, 1)
        XCTAssertEqual(cam.photosTaken, 1)
        XCTAssertEqual(cam.capturesIgnored, 1)

        await engine.stop()
        await task.value
    }
    func testLensTestAndFocusStackShotsArriveAsPairs() async throws {
        // Lens Test and Focus Stacking had the same short wait as Star Focus
        // Meter before 0.9.10, so with RAW+JPEG they could lose shots too.
        for kind in [SideShot.lensTest, SideShot.focusStack] {
            let cam = FakePentaxCamera(fileSize: 100_000)
            cam.rawPlusJpeg = true
            cam.busyWhileHolding = true
            cam.exposure = 0.2
            let events = EventBox()
            let engine = makeEngine(cam, events: events)
            let task = Task { await engine.run() }
            await waitFor { events.connected != nil }

            for i in 0..<3 {
                if i > 0 {
                    if kind == .focusStack {
                        await engine.enqueue(.focus(steps: 2))
                    } else {
                        await engine.enqueue(.pause(seconds: 0.05))
                    }
                }
                await engine.enqueue(.sideShot(kind, autofocus: false))
            }
            await waitFor(10) { events.sideShots(kind).count >= 6 }
            XCTAssertEqual(cam.photosTaken, 3, "\(kind)")
            XCTAssertEqual(cam.capturesIgnored, 0, "\(kind)")
            let names = events.sideShots(kind).map { $0.url.lastPathComponent }
            XCTAssertEqual(names, ["IMGP0001.JPG", "IMGP0001.DNG", "IMGP0002.JPG", "IMGP0002.DNG", "IMGP0003.JPG", "IMGP0003.DNG"], "\(kind)")
            XCTAssertNil(events.photoSaved)

            await engine.stop()
            await task.value
        }
    }

    func testAMissedShotIsReportedToItsOwnTool() async throws {
        for kind in [SideShot.lensTest, SideShot.focusStack] {
            let cam = FakePentaxCamera(fileSize: 100_000)
            cam.skipCaptures = 1
            let events = EventBox()
            let engine = makeEngine(cam, events: events, grace: 0.3)
            let task = Task { await engine.run() }
            await waitFor { events.connected != nil }

            await engine.enqueue(.sideShot(kind, autofocus: false))
            await waitFor { !events.missed.isEmpty }
            XCTAssertEqual(events.missed.count, 1, "\(kind)")
            XCTAssertEqual(events.missed.first ?? nil, kind)
            XCTAssertTrue(events.sideShots(kind).isEmpty)

            await engine.stop()
            await task.value
        }
    }
}
