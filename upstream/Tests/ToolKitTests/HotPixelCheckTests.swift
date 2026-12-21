import Foundation
import ImageKit
import ToolKit

private func check(_ stem: String, minutesAgo: Double, model: String = "PENTAX K-1", bodyID: String? = "body-a",
                   width: Int = 100, pixels: [HotPixel]) -> HotPixelRecord {
    HotPixelRecord(fileStem: stem, date: Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60), model: model,
                   photoName: "\(stem).PEF", width: width, height: 80, exposure: "30 s", iso: 1600, temperature: 24,
                   shutterCount: nil, sensitivity: "Medium", threshold: 40, backgroundMean: 6, truncated: false,
                   pixels: pixels, bodyID: bodyID)
}

final class HotPixelCheckTests: XCTestCase {
    func testHistoryStoreSavesAndLoadsNewestFirst() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("HotPixelCheckTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HotPixelHistoryStore(folder: folder)
        let older = check("older", minutesAgo: 60, pixels: [HotPixel(x: 10, y: 10, level: 200)])
        let newer = check("newer", minutesAgo: 1, pixels: [HotPixel(x: 10, y: 10, level: 210), HotPixel(x: 50, y: 40, level: 90)])
        try store.save(older)
        try store.save(newer)
        let loaded = store.load()
        XCTAssertEqual(loaded.map(\.fileStem), ["newer", "older"])
        XCTAssertEqual(loaded.first, newer)
        store.delete(older)
        XCTAssertEqual(store.load().map(\.fileStem), ["newer"])
    }

    func testPreviousIsTheSameBodyAndSize() {
        let latest = check("latest", minutesAgo: 0, pixels: [HotPixel(x: 10, y: 10, level: 200), HotPixel(x: 50, y: 40, level: 90)])
        let otherBody = check("other", minutesAgo: 5, bodyID: "body-b", pixels: [])
        let otherSize = check("size", minutesAgo: 10, width: 120, pixels: [])
        let match = check("match", minutesAgo: 20, pixels: [HotPixel(x: 11, y: 10, level: 190), HotPixel(x: 70, y: 70, level: 150)])
        let history = [latest, otherBody, otherSize, match]
        let directory = BodyDirectory()
        let previous = HotPixelCheck.previous(of: latest, in: history) { HotPixelCheck.sameBody($0, $1, directory: directory) }
        XCTAssertEqual(previous?.fileStem, "match")
        if let previous {
            let comparison = HotPixelCheck.compare(latest, with: previous)
            XCTAssertEqual(comparison.new.count, 1)
            XCTAssertEqual(comparison.still.count, 1)
            XCTAssertEqual(comparison.gone.count, 1)
        }
    }
}
