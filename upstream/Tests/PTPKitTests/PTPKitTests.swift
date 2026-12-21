import Foundation
@testable import PTPKit

final class ContainerTests: XCTestCase {
    func testCommandContainer() {
        let bytes = PTPOperation(0x9011, [0, 3, 0, 0, 0]).commandContainer(transactionID: 7)
        XCTAssertEqual(bytes.count, 32)
        XCTAssertEqual(Array(bytes[0..<4]), [32, 0, 0, 0])
        XCTAssertEqual(Array(bytes[4..<6]), [1, 0])          // command block
        XCTAssertEqual(Array(bytes[6..<8]), [0x11, 0x90])
        XCTAssertEqual(Array(bytes[8..<12]), [7, 0, 0, 0])
        XCTAssertEqual(Array(bytes[16..<20]), [3, 0, 0, 0])
    }

    func testResponseContainer() {
        var w = ByteWriter()
        w.u32(20); w.u16(3); w.u16(0x2001); w.u32(5); w.u32(0x10); w.u32(0x1234)
        let parsed = PTPResult.parseResponseContainer(w.bytes)
        XCTAssertEqual(parsed?.code, 0x2001)
        XCTAssertEqual(parsed?.params, [0x10, 0x1234])
        XCTAssertNil(PTPResult.parseResponseContainer([1, 2, 3]))
    }

    func testStripDataHeaderOnlyWhenItIsOne() {
        var w = ByteWriter()
        w.u32(16); w.u16(2); w.u16(0x900F); w.u32(1); w.u32(0xAABBCCDD)
        let stripped = PTPResult.stripDataContainerHeader(w.bytes, opcode: 0x900F)
        XCTAssertTrue(stripped.stripped)
        XCTAssertEqual(stripped.data, [0xDD, 0xCC, 0xBB, 0xAA])
        let plain: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
        XCTAssertEqual(PTPResult.stripDataContainerHeader(plain, opcode: 0x900D).data, plain)
    }
}

final class DatasetTests: XCTestCase {
    func testDeviceInfo() throws {
        let info = try DeviceInfo(FakePentaxCamera.deviceInfo(model: "PENTAX K-1"))
        XCTAssertEqual(info.model, "PENTAX K-1")
        XCTAssertEqual(info.manufacturer, "RICOH IMAGING COMPANY, LTD.")
        XCTAssertEqual(info.deviceVersion, "1.50")
        XCTAssertTrue(info.operations.contains(0x9001))
        XCTAssertFalse(info.report.contains("1234567"), "serial number stays out of reports")
    }

    func testBigEndianStringFromK1() throws {
        // Bytes the K-1 sent in vendor mode: count 17, then "pentax.jp: 1.0; " big-endian.
        var bytes: [UInt8] = [17]
        for ch in "pentax.jp: 1.0; ".utf16 { bytes += [UInt8(ch >> 8), UInt8(ch & 0xff)] }
        bytes += [0, 0]
        var r = ByteReader(bytes)
        XCTAssertEqual(try r.ptpString(), "pentax.jp: 1.0; ")
        XCTAssertEqual(r.remaining, 0)
    }

    func testEnumerationDescriptor() throws {
        let cam = FakePentaxCamera()
        let desc = try DevicePropDesc(cam.propDesc(0xD00F).data)
        XCTAssertEqual(desc.dataType, .uint64)
        XCTAssertEqual(desc.allowedValues.count, 4)
        XCTAssertEqual(PentaxFormat.shutter(desc.current), "1/125")
        XCTAssertEqual(PentaxFormat.shutter(desc.allowedValues[3]), "2\"")
        XCTAssertEqual(PentaxFormat.aperture(5.6), "f/5.6")
        XCTAssertEqual(PentaxFormat.evRaw(-700, allowed: [-3000, 3000]), "-0.7")
    }

    func testSignedRangeDescriptor() throws {
        let cam = FakePentaxCamera()
        let desc = try DevicePropDesc(cam.propDesc(0x5010).data)
        XCTAssertEqual(desc.dataType, .int16)
        let values = desc.allowedValues
        XCTAssertEqual(values.first, -3000)
        XCTAssertEqual(values.last, 3000)
        XCTAssertEqual(values.count, 13)
        XCTAssertEqual(PTPDataType.int16.encode(-333), [0xB3, 0xFE])
    }

    func testConditions() throws {
        let cam = FakePentaxCamera()
        cam.vendorMode = true
        let c = try PentaxConditions(cam.conditionsBlock())
        XCTAssertFalse(c.hasCandidate)
        XCTAssertEqual(c.exposureMode, 8)
        XCTAssertEqual(c.iso, 200)
        XCTAssertEqual(c.writingFormat, 1)
        XCTAssertEqual(c.apertureText, "f/8")
        XCTAssertThrowsError(try PentaxConditions([UInt8](repeating: 0, count: 100)))
    }
}

final class ModelTests: XCTestCase {
    func testIdentify() {
        XCTAssertEqual(PentaxModel.identify(deviceModel: "PENTAX K-1", usbProductID: nil)?.modelNumber, 77970)
        XCTAssertEqual(PentaxModel.identify(deviceModel: "PENTAX K-1 Mark II", usbProductID: nil)?.modelNumber, 78400)
        XCTAssertEqual(PentaxModel.identify(deviceModel: "PENTAX KP", usbProductID: nil)?.focusFamily, .new)
        XCTAssertNil(PentaxModel.identify(deviceModel: "PENTAX K-3 II", usbProductID: nil))
        XCTAssertEqual(PentaxModel.identify(deviceModel: "", usbProductID: 0x017F)?.name, "KP")
        XCTAssertEqual(PentaxModel.identify(deviceModel: "K-1", usbProductID: 0x0179)?.name, "K-1")
    }

    func testWhichBodiesConnectOverUSB() {
        XCTAssertTrue(PentaxModel.connectsOverUSB(model: "PENTAX KP"))
        XCTAssertTrue(PentaxModel.connectsOverUSB(model: "PENTAX K-3 Mark III   "))
        XCTAssertTrue(PentaxModel.connectsOverUSB(model: "RICOH PENTAX K-1 Mark II"))
        XCTAssertTrue(PentaxModel.connectsOverUSB(model: "K-1"))
        XCTAssertFalse(PentaxModel.connectsOverUSB(model: "PENTAX K10D       "))
        XCTAssertFalse(PentaxModel.connectsOverUSB(model: "PENTAX K-3 II"))
        XCTAssertFalse(PentaxModel.connectsOverUSB(model: "PENTAX K-30"))
        XCTAssertFalse(PentaxModel.connectsOverUSB(model: "PENTAX K-5"))
    }

    func testOlderPentaxBodyIsNamedInTheLog() {
        XCTAssertTrue(PentaxModel.looksLikePentax(deviceName: "K10D"))
        XCTAssertTrue(PentaxModel.looksLikePentax(deviceName: "PENTAX K-5"))
        XCTAssertTrue(PentaxModel.looksLikePentax(deviceName: "K-x"))
        XCTAssertTrue(PentaxModel.looksLikePentax(deviceName: "*ist DS"))
        XCTAssertFalse(PentaxModel.looksLikePentax(deviceName: "iPhone"))
        XCTAssertFalse(PentaxModel.looksLikePentax(deviceName: "Kitchen scanner"))
        XCTAssertFalse(PentaxModel.looksLikePentax(deviceName: nil))

        let k10d = PentaxModel.ignoredDeviceNote(name: "K10D", usbVendorID: 0)
        XCTAssertTrue(k10d.hasPrefix("\"K10D\" looks like a Pentax camera that this app can't connect to over USB"))
        XCTAssertTrue(k10d.contains("dropped on Camera Info"))
        XCTAssertTrue(PentaxModel.ignoredDeviceNote(name: "Scanner", usbVendorID: 0).contains("gave no USB maker ID"))
        XCTAssertEqual(PentaxModel.ignoredDeviceNote(name: "iPhone", usbVendorID: 0x05AC), "Not a Pentax/Ricoh camera; ignoring it")
    }
}

final class TransferTests: XCTestCase {
    func testCandidateInfo() throws {
        var w = ByteWriter()
        w.u8(2); w.u8(0); w.u8(0); w.u8(12)
        for u in "IMGP0042.PEF".utf16 { w.u16(u) }
        let info = try PentaxCandidateInfo(w.bytes)
        XCTAssertEqual(info.fileName, "IMGP0042.PEF")
        XCTAssertEqual(info.formatExtension, "PEF")
    }

    func testUnsafeNamesAreRejected() {
        XCTAssertNil(FileNaming.safeCameraName("../evil.JPG"))
        XCTAssertNil(FileNaming.safeCameraName(".hidden.JPG"))
        XCTAssertEqual(FileNaming.safeCameraName("IMGP0001.JPG"), "IMGP0001.JPG")
    }

    func testUniqueURL() {
        let folder = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["IMGP0001.JPG", "IMGP0001-1.JPG"]
        let url = FileNaming.uniqueURL(in: folder, fileName: "IMGP0001.JPG") { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(url.lastPathComponent, "IMGP0001-2.JPG")
    }

    func testAssemblerWithSeek() throws {
        var a = TransferAssembler()
        try a.apply(PentaxFileOperation(.begin))
        try a.write([1, 2, 3, 4][...])
        try a.apply(PentaxFileOperation(.seekFromStart, 1))
        try a.write([9, 9][...])
        try a.apply(PentaxFileOperation(.seekFromEnd, 0))
        try a.write([5][...])
        try a.apply(PentaxFileOperation(.end))
        XCTAssertEqual(a.data, [1, 9, 9, 4, 5])
        XCTAssertThrowsError(try a.write([0][...]))
    }

    func testSecondBeginStartsTheFileOver() throws {
        var a = TransferAssembler()
        try a.apply(PentaxFileOperation(.begin))
        try a.apply(PentaxFileOperation(.seekFromStart, 0))
        try a.write([7, 7, 7][...])
        try a.apply(PentaxFileOperation(.begin))
        XCTAssertEqual(a.restarts, 1)
        XCTAssertEqual(a.data, [])
        XCTAssertEqual(a.position, 0)
        try a.write([1, 2][...])
        try a.apply(PentaxFileOperation(.end))
        XCTAssertEqual(a.data, [1, 2])
    }

    /// One little-endian image directory: LONG entries with rising tags, then
    /// the next-directory link.
    private func directory(_ tags: [UInt16], next: UInt32 = 0) -> ArraySlice<UInt8> {
        var w = ByteWriter()
        w.u16(UInt16(tags.count))
        for tag in tags {
            w.u16(tag); w.u16(4); w.u32(1); w.u32(0)
        }
        w.u32(next)
        return w.bytes[...]
    }

    private func le32(_ v: UInt32) -> ArraySlice<UInt8> {
        var w = ByteWriter()
        w.u32(v)
        return w.bytes[...]
    }

    /// Sends a Pixel Shift DNG the way a K-3 Mark III does: the first
    /// directory, then three more frames each after a seek, then the three
    /// links filled in at the end. `lastLink` is the value sent for the third.
    private func pixelShiftTransfer(lastLink: UInt32) throws -> TransferAssembler {
        var a = TransferAssembler()
        try a.apply(PentaxFileOperation(.begin))
        try a.apply(PentaxFileOperation(.seekFromStart, 0))
        try a.write([0x49, 0x49, 0x2A, 0, 8, 0, 0, 0][...])
        try a.write(directory([0x00FE, 0x0100]))            // at 8, link at 34
        try a.write(ArraySlice(repeating: 0xAB, count: 62))  // frame data to 100
        try a.apply(PentaxFileOperation(.seekFromStart, 101))
        try a.write(directory([0x00FE, 0x0100, 0x0101]))    // at 101, link at 139
        try a.apply(PentaxFileOperation(.seekFromStart, 160))
        try a.write(directory([0x00FE, 0x0100, 0x0101]))    // at 160, link at 198
        try a.apply(PentaxFileOperation(.seekFromStart, 220))
        try a.write(directory([0x00FE, 0x0100, 0x0101]))    // at 220, link 0
        try a.write(ArraySlice(repeating: 0xCD, count: 40))
        try a.apply(PentaxFileOperation(.seekFromStart, 34))
        try a.write(le32(101))
        try a.apply(PentaxFileOperation(.seekFromStart, 139))
        try a.write(le32(160))
        try a.apply(PentaxFileOperation(.seekFromStart, 198))
        try a.write(le32(lastLink))
        try a.apply(PentaxFileOperation(.end))
        return a
    }

    func testBrokenPixelShiftLinkIsMended() throws {
        // The value a K-3 Mark III sent for the last link of K3MG1006.DNG.
        var a = try pixelShiftTransfer(lastLink: 0x5650F3DC)
        XCTAssertEqual(TIFFChain.directoryOffsets(a.data), [8, 101, 160])
        let size = a.data.count
        let notes = a.mendDirectoryLinks()
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(TIFFChain.directoryOffsets(a.data), [8, 101, 160, 220])
        XCTAssertEqual(Array(a.data[198..<202]), [220, 0, 0, 0])
        XCTAssertEqual(a.data.count, size)
    }

    func testGoodDirectoryChainIsLeftAlone() throws {
        var a = try pixelShiftTransfer(lastLink: 220)
        let before = a.data
        XCTAssertEqual(a.mendDirectoryLinks(), [])
        XCTAssertEqual(a.data, before)
        XCTAssertEqual(TIFFChain.directoryOffsets(a.data), [8, 101, 160, 220])

        // A JPEG is never touched.
        var j = TransferAssembler()
        try j.apply(PentaxFileOperation(.begin))
        try j.write([0xFF, 0xD8, 0xFF, 0xE1, 1, 2, 3, 4, 0xFF, 0xD9][...])
        try j.apply(PentaxFileOperation(.end))
        XCTAssertEqual(j.mendDirectoryLinks(), [])
        XCTAssertEqual(j.data, [0xFF, 0xD8, 0xFF, 0xE1, 1, 2, 3, 4, 0xFF, 0xD9])
    }
}

final class EngineTests: XCTestCase {
    private func makeEngine(_ cam: FakePentaxCamera, writer: MemoryWriter, events: EventBox) -> TetherEngine {
        TetherEngine(transport: cam, usbProductID: 0x0179,
                     config: EngineConfig(folder: URL(fileURLWithPath: "/tmp/pentaxtether-test"), blockSize: 256 * 1024, pollInterval: 0.01),
                     writer: writer, log: { _ in }, emit: { events.add($0) })
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testConnectCaptureDownloadAndQuit() async throws {
        let cam = FakePentaxCamera(fileSize: 1_234_567)
        let writer = MemoryWriter()
        let events = EventBox()
        let engine = makeEngine(cam, writer: writer, events: events)
        let task = Task { await engine.run() }

        await waitFor { events.connected != nil }
        let summary = events.connected
        XCTAssertEqual(summary?.model?.name, "K-1")
        XCTAssertEqual(summary?.vendorMode, true)

        await engine.enqueue(.capture(autofocus: true))
        await waitFor { events.photoSaved != nil }
        let saved = events.photoSaved
        XCTAssertEqual(saved?.url.lastPathComponent, "IMGP0001.JPG")
        let stored: [UInt8]? = writer.lock.sync { writer.files["IMGP0001.JPG"] }
        XCTAssertEqual(stored, cam.file)
        XCTAssertEqual(saved?.check, "JPEG, end marker present")

        await engine.stop()
        await task.value
        let ops = cam.operations
        XCTAssertTrue(ops.contains(PentaxOp.deleteTransferCandidate), "file is finalized after saving")
        let capture: PTPOperation? = cam.lock.sync { cam.log.first { $0.code == PentaxOp.initiateCapture } }
        XCTAssertEqual(capture?.params, [0, 3, 0, 0, 0])
        let last: PTPOperation? = cam.lock.sync { cam.log.last { $0.code == PentaxOp.setVendorMode } }
        XCTAssertEqual(last?.params[2], 0, "vendor mode is switched off on the way out")
    }

    func testDownloadFollowsTheCameraStartingTheFileOver() async throws {
        let cam = FakePentaxCamera(fileSize: 600_000)
        cam.falseStarts = 3
        let writer = MemoryWriter()
        let events = EventBox()
        let engine = makeEngine(cam, writer: writer, events: events)
        let task = Task { await engine.run() }

        await waitFor { events.connected != nil }
        await engine.enqueue(.capture(autofocus: true))
        await waitFor(8) { events.photoSaved != nil }
        let stored: [UInt8]? = writer.lock.sync { writer.files["IMGP0001.JPG"] }
        XCTAssertEqual(stored, cam.file)
        XCTAssertEqual(events.photoSaved?.check, "JPEG, end marker present")

        await engine.stop()
        await task.value
    }

    func testControlsAndSetting() async throws {
        let cam = FakePentaxCamera()
        let events = EventBox()
        let engine = makeEngine(cam, writer: MemoryWriter(), events: events)
        let task = Task { await engine.run() }
        await waitFor { events.controls(count: 4) != nil }
        let controls = events.controls(count: 4) ?? []
        XCTAssertEqual(controls.map(\.kind), [.aperture, .shutter, .iso, .exposureComp])
        XCTAssertEqual(controls.first?.currentLabel, "f/8")

        await engine.enqueue(.setProperty(code: 0x5007, value: 560))
        await waitFor { cam.lock.sync { () -> Int64 in cam.aperture } == 560 }
        let written: [UInt8]? = cam.lock.sync { cam.dataOutLog.last?.1 }
        XCTAssertEqual(written, [0x30, 0x02])
        await engine.stop()
        await task.value
    }

    func testPropertiesAreReadAndMissingOnesAreSkipped() async throws {
        let cam = FakePentaxCamera()
        let events = EventBox()
        let engine = makeEngine(cam, writer: MemoryWriter(), events: events)
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }
        await engine.enqueue(.readProperties([0x5005, 0x500E, 0x500A]))
        await waitFor { events.properties(count: 1) != nil }
        let first = events.properties(count: 1) ?? []
        XCTAssertEqual(first.map(\.code), [0x5005, 0x500A])
        XCTAssertEqual(first.first?.current, 2)
        XCTAssertEqual(first.first?.allowed, [2, 4, 5, 6, 7, 0x8001])
        XCTAssertEqual(first.first?.writable, true)
        XCTAssertEqual(first.last?.current, 0x8001)
        XCTAssertEqual(first.last?.writable, false)

        // 0x500E isn't on this camera, so the second read doesn't ask for it,
        // and reading never writes anything.
        await engine.enqueue(.readProperties([0x5005, 0x500E, 0x500A]))
        await waitFor { events.properties(count: 2) != nil }
        let asked = cam.lock.sync { cam.log.filter { $0.code == PTPCode.getDevicePropDesc && $0.params.first == 0x500E }.count }
        XCTAssertEqual(asked, 1)
        let writes = cam.lock.sync { cam.dataOutLog.count }
        XCTAssertEqual(writes, 0)
        await engine.stop()
        await task.value
    }

    func testWhiteBalanceIsWrittenOnlyWhenTheCameraListsIt() async throws {
        let cam = FakePentaxCamera()
        let events = EventBox()
        let engine = makeEngine(cam, writer: MemoryWriter(), events: events)
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }

        // Daylight (4) is listed: written as a uint16, then read back.
        await engine.enqueue(.writeProperty(code: 0x5005, value: 4))
        await waitFor { events.properties(count: 1) != nil }
        XCTAssertEqual(cam.lock.sync { cam.whiteBalance }, 4)
        let written: [UInt8]? = cam.lock.sync { cam.dataOutLog.last?.1 }
        XCTAssertEqual(written, [0x04, 0x00])
        XCTAssertEqual(events.properties(count: 1)?.first?.current, 4)

        // 9 isn't listed, and focus mode (0x500A) is read-only: nothing is sent.
        await engine.enqueue(.writeProperty(code: 0x5005, value: 9))
        await engine.enqueue(.writeProperty(code: 0x500A, value: 1))
        await waitFor { events.problems.count >= 2 }
        XCTAssertEqual(cam.lock.sync { cam.dataOutLog.count }, 1)
        XCTAssertEqual(cam.lock.sync { cam.whiteBalance }, 4)
        await engine.stop()
        await task.value
    }

    func testUnknownModelFallsBackToBasicMode() async throws {
        let cam = FakePentaxCamera()
        cam.model = "PENTAX K-5"
        let events = EventBox()
        let engine = TetherEngine(transport: cam, usbProductID: 0x0164,
                                  config: EngineConfig(folder: URL(fileURLWithPath: "/tmp/x"), pollInterval: 0.01),
                                  writer: MemoryWriter(), log: { _ in }, emit: { events.add($0) })
        let task = Task { await engine.run() }
        await waitFor { events.connected != nil }
        XCTAssertEqual(events.connected?.vendorMode, false)
        XCTAssertFalse(cam.operations.contains(PentaxOp.setVendorMode))
        await engine.stop()
        await task.value
    }

    func testBasicModeKnowsWhenTheCameraCantTakePhotos() async throws {
        for standardCapture in [false, true] {
            let cam = FakePentaxCamera()
            cam.model = "PENTAX K-3 II"
            cam.hasStandardCapture = standardCapture
            let events = EventBox()
            let engine = TetherEngine(transport: cam, usbProductID: 0x017B,
                                      config: EngineConfig(folder: URL(fileURLWithPath: "/tmp/x"), pollInterval: 0.01),
                                      writer: MemoryWriter(), log: { _ in }, emit: { events.add($0) })
            let task = Task { await engine.run() }
            await waitFor { events.connected != nil && !events.problems.isEmpty }
            XCTAssertEqual(events.connected?.vendorMode, false)
            XCTAssertEqual(events.connected?.canInitiateCapture, standardCapture)
            let problem = events.problems.first ?? ""
            if standardCapture {
                XCTAssertTrue(problem.contains("only basic mode is available"))
            } else {
                XCTAssertTrue(problem.contains("Take Photo is off"))
                XCTAssertTrue(problem.contains("Camera Info"))
            }
            await engine.stop()
            await task.value
        }
    }
}
