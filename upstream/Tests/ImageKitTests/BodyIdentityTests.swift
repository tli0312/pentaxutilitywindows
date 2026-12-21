import Foundation
@testable import ImageKit

final class BodyIdentityTests: XCTestCase {
    private let salt = Data((0..<32).map { UInt8($0) })

    func testSerialIsNormalized() {
        XCTAssertEqual(BodyIdentity.normalizedSerial("1234567"), "1234567")
        XCTAssertEqual(BodyIdentity.normalizedSerial(" 0001234567\0"), "1234567")
        XCTAssertEqual(BodyIdentity.normalizedSerial("ab-12 34"), "AB1234")
        XCTAssertNil(BodyIdentity.normalizedSerial(""))
        XCTAssertNil(BodyIdentity.normalizedSerial("0000000"))
        XCTAssertNil(BodyIdentity.normalizedSerial("12"))
        XCTAssertFalse(BodyIdentity.isPlausibleSerial("12\u{01}34567"))
        XCTAssertTrue(BodyIdentity.isPlausibleSerial("4123456"))
    }

    /// HMAC-SHA256 of "1234567" with the key 00 01 … 1F, worked out separately.
    func testBodyIDIsAKeyedHashOfTheSerial() {
        XCTAssertEqual(BodyIdentity.bodyID(serial: "1234567", salt: salt), "f50688082299")
        XCTAssertEqual(BodyIdentity.bodyID(serial: "001234567 ", salt: salt), "f50688082299", "USB and photo spellings match")
        XCTAssertEqual(BodyIdentity.bodyID(serial: "1234567", salt: Data((1...32).map { UInt8($0) })), "1f76295ac9fc", "another Mac, another ID")
        XCTAssertTrue(BodyIdentity.bodyID(serial: "", salt: salt) == nil)
        XCTAssertTrue(BodyIdentity.bodyID(serial: "1234567", salt: Data()) == nil)
        XCTAssertEqual(BodyIdentity.makeSalt().count, 32)
        XCTAssertTrue(BodyIdentity.makeSalt() != BodyIdentity.makeSalt())
    }

    func testSerialNeverPrints() {
        let serial = CameraSerial("1234567")
        XCTAssertFalse("\(serial)".contains("123"))
        XCTAssertFalse(String(reflecting: serial).contains("123"))
        XCTAssertFalse(String(describing: [serial]).contains("123"))
    }

    func testFirstBodyOfAModelTakesTheOlderHistory() {
        var d = BodyDirectory()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        // Before any body is seen, older entries stay grouped by model.
        XCTAssertEqual(d.groupKey(model: "PENTAX K-1", bodyID: nil), "model:K-1")
        XCTAssertTrue(d.note(id: "aaaaaaaaaaaa", model: "PENTAX K-1", at: day))
        XCTAssertFalse(d.note(id: "aaaaaaaaaaaa", model: "PENTAX K-1", at: day.addingTimeInterval(60)))
        XCTAssertTrue(d.note(id: "bbbbbbbbbbbb", model: "PENTAX K-1 ", at: day.addingTimeInterval(3600)))
        XCTAssertTrue(d.note(id: "cccccccccccc", model: "PENTAX KP", at: day))
        XCTAssertEqual(d.groupKey(model: "PENTAX K-1", bodyID: nil), "body:aaaaaaaaaaaa")
        XCTAssertEqual(d.groupKey(model: "PENTAX K-1", bodyID: "bbbbbbbbbbbb"), "body:bbbbbbbbbbbb")
        XCTAssertEqual(d.groupKey(model: "PENTAX KP", bodyID: nil), "body:cccccccccccc")
        XCTAssertEqual(d.name(model: "PENTAX K-1", bodyID: "aaaaaaaaaaaa"), "PENTAX K-1 (1)")
        XCTAssertEqual(d.name(model: "PENTAX K-1", bodyID: "bbbbbbbbbbbb"), "PENTAX K-1 (2)")
        XCTAssertEqual(d.name(model: "PENTAX KP", bodyID: "cccccccccccc"), "PENTAX KP")
        d.olderHistoryOwner["K-1"] = "bbbbbbbbbbbb"
        XCTAssertEqual(d.groupKey(model: "PENTAX K-1", bodyID: nil), "body:bbbbbbbbbbbb")
    }

    func testNicknames() {
        var d = BodyDirectory()
        d.note(id: "aaaaaaaaaaaa", model: "PENTAX K-1", at: Date())
        d.setNickname("  Main K-1 ", for: "aaaaaaaaaaaa")
        XCTAssertEqual(d.name(model: "PENTAX K-1", bodyID: "aaaaaaaaaaaa"), "Main K-1")
        d.setNickname("", for: "aaaaaaaaaaaa")
        XCTAssertEqual(d.name(model: "PENTAX K-1", bodyID: "aaaaaaaaaaaa"), "PENTAX K-1")
    }

    /// When the USB serial and the photo serial give different IDs, linking
    /// them makes one body.
    func testLinkingFoldsASecondID() {
        var d = BodyDirectory()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        d.note(id: "usbusbusbusb", model: "PENTAX KP", at: day)
        d.setNickname("Travel KP", for: "usbusbusbusb")
        d.note(id: "photophotoph", model: "PENTAX KP", at: day.addingTimeInterval(10))
        d.link("usbusbusbusb", to: "photophotoph")
        XCTAssertEqual(d.bodies.count, 1)
        XCTAssertEqual(d.canonical("usbusbusbusb"), "photophotoph")
        XCTAssertEqual(d.groupKey(model: "PENTAX KP", bodyID: "usbusbusbusb"), "body:photophotoph")
        XCTAssertEqual(d.groupKey(model: "PENTAX KP", bodyID: nil), "body:photophotoph")
        XCTAssertEqual(d.name(model: "PENTAX KP", bodyID: "photophotoph"), "Travel KP")
        XCTAssertEqual(d.bodies.first?.firstSeen, day)
        d.link("usbusbusbusb", to: "photophotoph")
        XCTAssertEqual(d.bodies.count, 1, "linking twice changes nothing")
    }

    func testDirectoryRoundTrips() throws {
        var d = BodyDirectory()
        d.note(id: "aaaaaaaaaaaa", model: "PENTAX K-1", at: Date(timeIntervalSince1970: 1_800_000_000))
        d.setNickname("Main", for: "aaaaaaaaaaaa")
        d.link("dddddddddddd", to: "aaaaaaaaaaaa")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(BodyDirectory.self, from: encoder.encode(d))
        XCTAssertTrue(back == d)
    }
}
