import Foundation
@testable import PTPKit

final class CameraClockTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    func testFormatAndParse() {
        let when = date(2026, 12, 14, 9, 5, 7)
        XCTAssertEqual(PTPDateTime.format(when, timeZone: utc), "20261214T090507")
        let tokyo = TimeZone(secondsFromGMT: 9 * 3600)!
        XCTAssertEqual(PTPDateTime.format(when, timeZone: tokyo), "20261214T180507")
        XCTAssertEqual(PTPDateTime.parse("20261214T090507", timeZone: utc), when)
        XCTAssertEqual(PTPDateTime.parse("20261214T180507", timeZone: tokyo), when)
        XCTAssertEqual(PTPDateTime.parse("20261214T090507.5", timeZone: utc), when.addingTimeInterval(0.5))
        XCTAssertEqual(PTPDateTime.parse("20261214T090507Z", timeZone: tokyo), when)
        XCTAssertEqual(PTPDateTime.parse("20261214T100507+0100", timeZone: utc), when)
        XCTAssertEqual(PTPDateTime.parse("20261214T040507.0-0500", timeZone: utc), when)
    }

    func testBadClockTextIsRejected() {
        XCTAssertNil(PTPDateTime.parse(""))
        XCTAssertNil(PTPDateTime.parse("2026-12-14 09:05:07"))
        XCTAssertNil(PTPDateTime.parse("20261314T090507"))
        XCTAssertNil(PTPDateTime.parse("20261214T250507"))
        XCTAssertNil(PTPDateTime.parse("20261214T090507X"))
    }

    func testPTPStringRoundTrip() throws {
        var w = ByteWriter()
        w.ptpString("20261214T090507")
        XCTAssertEqual(w.bytes.count, 1 + 16 * 2)
        XCTAssertEqual(w.bytes[0], 16)
        var r = ByteReader(w.bytes)
        XCTAssertEqual(try r.ptpString(), "20261214T090507")
        var empty = ByteWriter()
        empty.ptpString("")
        XCTAssertEqual(empty.bytes, [0])
    }

    private func makeEngine(_ cam: FakePentaxCamera, events: EventBox) -> TetherEngine {
        TetherEngine(transport: cam, usbProductID: 0x0179,
                     config: EngineConfig(folder: URL(fileURLWithPath: "/tmp/pentaxutility-test/save", isDirectory: true),
                                          blockSize: 256 * 1024, pollInterval: 0.01,
                                          sideShotFolder: URL(fileURLWithPath: "/tmp/pentaxutility-test/side", isDirectory: true)),
                     writer: MemoryWriter(), log: { _ in }, emit: { events.add($0) })
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testReadAndSetTheClock() async throws {
        let cam = FakePentaxCamera()
        let events = EventBox()
        let engine = makeEngine(cam, events: events)
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }

        await engine.enqueue(.readClock)
        await waitFor { events.clockReadings.count >= 1 }
        let first = events.clockReadings.first
        XCTAssertEqual(first?.text, "20240101T120000")
        XCTAssertEqual(first?.listed, true)
        XCTAssertEqual(first?.writable, true)
        XCTAssertNil(first?.problem)
        XCTAssertEqual(first?.justSet, false)
        XCTAssertTrue((first?.offset ?? 0) < -86_400, "an old camera clock is behind the Mac")
        XCTAssertFalse(cam.operations.contains(PTPCode.setDevicePropValue), "reading changes nothing")

        await engine.enqueue(.setClock)
        await waitFor { events.clockReadings.count >= 2 }
        let set = events.clockReadings.last
        XCTAssertEqual(set?.justSet, true)
        XCTAssertNil(set?.problem)
        XCTAssertTrue(abs(set?.offset ?? 99) < 2, "after setting, the camera is within a second or so: \(String(describing: set?.offset))")
        let written: [UInt8]? = cam.lock.sync { cam.dataOutLog.last { $0.0 == PTPCode.setDevicePropValue }?.1 }
        var r = ByteReader(written ?? [])
        XCTAssertEqual(try r.ptpString().count, 15)

        await engine.stop()
        await task.value
    }

    func testCameraWithoutAClock() async throws {
        let cam = FakePentaxCamera()
        cam.clockText = nil
        let events = EventBox()
        let engine = makeEngine(cam, events: events)
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }

        await engine.enqueue(.readClock)
        await waitFor { events.clockReadings.count >= 1 }
        let reading = events.clockReadings.first
        XCTAssertNil(reading?.text)
        XCTAssertEqual(reading?.listed, false)
        XCTAssertEqual(reading?.problem, "This camera doesn't offer its date and time over USB.")

        await engine.enqueue(.setClock)
        await waitFor { events.clockReadings.count >= 2 }
        XCTAssertEqual(events.clockReadings.last?.justSet, false)
        XCTAssertTrue(events.clockReadings.last?.problem?.contains("refused") ?? false)

        await engine.stop()
        await task.value
    }
}
