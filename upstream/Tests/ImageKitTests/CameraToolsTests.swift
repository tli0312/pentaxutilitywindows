import Foundation
@testable import ImageKit

/// Builds small TIFF structures for the maker note tests.
private struct TIFFBytes {
    let big: Bool
    var bytes: [UInt8] = []

    mutating func u16(_ v: UInt16) { bytes += big ? [UInt8(v >> 8), UInt8(v & 0xFF)] : [UInt8(v & 0xFF), UInt8(v >> 8)] }
    mutating func u32(_ v: UInt32) {
        let b = [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
        bytes += big ? b : b.reversed()
    }

    /// One IFD whose values all fit in their entries. `value` is the 4-byte
    /// value field exactly as stored.
    static func ifd(big: Bool, _ entries: [(tag: UInt16, type: UInt16, count: UInt32, value: [UInt8])]) -> [UInt8] {
        var t = TIFFBytes(big: big)
        t.u16(UInt16(entries.count))
        for e in entries {
            t.u16(e.tag); t.u16(e.type); t.u32(e.count)
            t.bytes += (e.value + [0, 0, 0, 0]).prefix(4)
        }
        t.u32(0)
        return t.bytes
    }

    /// The value field of a LONG in this byte order.
    static func long(_ v: UInt32, big: Bool) -> [UInt8] {
        var t = TIFFBytes(big: big); t.u32(v); return t.bytes
    }
}

/// Date 2026-12-13, time 14:30:05, shutter count 12345 (raw bytes worked out
/// by hand from the formula), temperature 38 °C.
private let noteDate: [UInt8] = [0x07, 0xEA, 0x0C, 0x0D]
private let noteTime: [UInt8] = [0x0E, 0x1E, 0x05]
private let rawCount: [UInt8] = [0xF6, 0x0B, 0xC6, 0xCB]

private func pentaxEntries(big: Bool) -> [(tag: UInt16, type: UInt16, count: UInt32, value: [UInt8])] {
    [
        (0x0005, 4, 1, TIFFBytes.long(0x13222, big: big)),
        (0x0006, 7, 4, noteDate),
        (0x0007, 7, 3, noteTime),
        (0x0047, 6, 1, [38]),
        (0x005D, 7, 4, rawCount),
    ]
}

private func pentaxIFD(big: Bool) -> [UInt8] {
    TIFFBytes.ifd(big: big, pentaxEntries(big: big))
}

/// A whole TIFF: IFD0 with Make and Model, and either an Exif IFD holding the
/// maker note or DNGPrivateData holding it.
private func tiff(big: Bool, make: String, model: String, note: [UInt8], inDNGPrivateData: Bool = false) -> [UInt8] {
    var t = TIFFBytes(big: big)
    t.bytes += big ? [0x4D, 0x4D] : [0x49, 0x49]
    t.u16(42); t.u32(8)
    let makeBytes = Array(make.utf8) + [0], modelBytes = Array(model.utf8) + [0]
    let ifd0Size = 2 + 3 * 12 + 4
    let exifAt = 8 + ifd0Size
    let exifSize = inDNGPrivateData ? 0 : 2 + 12 + 4
    let makeAt = exifAt + exifSize
    let modelAt = makeAt + makeBytes.count
    let noteAt = modelAt + modelBytes.count

    t.u16(3)
    t.u16(0x010F); t.u16(2); t.u32(UInt32(makeBytes.count)); t.u32(UInt32(makeAt))
    t.u16(0x0110); t.u16(2); t.u32(UInt32(modelBytes.count)); t.u32(UInt32(modelAt))
    if inDNGPrivateData {
        t.u16(0xC634); t.u16(1); t.u32(UInt32(note.count)); t.u32(UInt32(noteAt))
    } else {
        t.u16(0x8769); t.u16(4); t.u32(1); t.u32(UInt32(exifAt))
    }
    t.u32(0)
    if !inDNGPrivateData {
        t.u16(1)
        t.u16(0x927C); t.u16(7); t.u32(UInt32(note.count)); t.u32(UInt32(noteAt))
        t.u32(0)
    }
    t.bytes += makeBytes + modelBytes + note
    return t.bytes
}

private func jpeg(withTIFF tiffBytes: [UInt8]) -> [UInt8] {
    let payload = Array("Exif\0\0".utf8) + tiffBytes
    let length = payload.count + 2
    return [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00,       // a small APP0 first
            0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)] + payload + [0xFF, 0xD9]
}

final class MakerNoteTests: XCTestCase {
    private func check(_ meta: PhotoMetadata?, model: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(meta?.make, "RICOH IMAGING COMPANY, LTD.", file: file, line: line)
        XCTAssertEqual(meta?.model, model, file: file, line: line)
        XCTAssertEqual(meta?.pentax?.shutterCount, 12345, file: file, line: line)
        XCTAssertEqual(meta?.pentax?.cameraTemperature, 38, file: file, line: line)
        XCTAssertEqual(meta?.pentax?.cameraDateTime, "2026-12-13 14:30:05", file: file, line: line)
        XCTAssertEqual(meta?.pentax?.modelID, 0x13222, file: file, line: line)
    }

    func testJPEGWithAOCNote() {
        let note = Array("AOC\0MM".utf8) + pentaxIFD(big: true)
        check(PentaxMetadataReader.read(jpeg(withTIFF: tiff(big: false, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX K-1", note: note))),
              model: "PENTAX K-1")
    }

    func testPEFLittleEndianNote() {
        let note = Array("AOC\0II".utf8) + pentaxIFD(big: false)
        check(PentaxMetadataReader.read(tiff(big: false, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX KP", note: note)),
              model: "PENTAX KP")
    }

    func testBlankByteOrderFallsBackToTheFile() {
        let note = Array("AOC\0  ".utf8) + pentaxIFD(big: true)
        check(PentaxMetadataReader.read(tiff(big: true, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX K-3 Mark III", note: note)),
              model: "PENTAX K-3 Mark III")
    }

    func testDNGPrivateData() {
        let note = Array("PENTAX \0MM".utf8) + pentaxIFD(big: true)
        check(PentaxMetadataReader.read(tiff(big: false, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX K-1 Mark II", note: note, inDNGPrivateData: true)),
              model: "PENTAX K-1 Mark II")
    }

    func testAdobeWrappedNote() {
        let inner = Array("AOC\0MM".utf8) + pentaxIFD(big: true)
        var wrapper = Array("Adobe\0MakN".utf8)
        let n = UInt32(inner.count + 6)
        wrapper += [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
        wrapper += Array("MM".utf8) + [0, 0, 0x10, 0x00] + inner
        check(PentaxMetadataReader.read(tiff(big: false, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX KP", note: wrapper, inDNGPrivateData: true)),
              model: "PENTAX KP")
    }

    /// The serial (0x0229) is the one value stored outside its entry: a
    /// "PENTAX \0" note counts the offset from the note's start.
    func testSerialFromPentaxNote() {
        var entries = pentaxEntries(big: true)
        let ifdSize = 2 + (entries.count + 1) * 12 + 4
        entries.append((0x0229, 2, 8, TIFFBytes.long(UInt32(10 + ifdSize), big: true)))
        let note = Array("PENTAX \0MM".utf8) + TIFFBytes.ifd(big: true, entries) + Array("1234567\0".utf8)
        let meta = PentaxMetadataReader.read(tiff(big: false, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX K-1 Mark II",
                                                  note: note, inDNGPrivateData: true))
        check(meta, model: "PENTAX K-1 Mark II")
        XCTAssertEqual(meta?.serialNumber?.value, "1234567")
        XCTAssertFalse(String(describing: meta).contains("1234567"), "the serial doesn't show when printed")
        XCTAssertFalse(String(reflecting: meta).contains("1234567"), "the serial doesn't show when dumped")
    }

    /// An "AOC\0" note in a JPEG counts the offset from the TIFF header.
    func testSerialFromAOCNote() {
        let make = "RICOH IMAGING COMPANY, LTD.", model = "PENTAX K-1"
        // Where tiff() puts the note: header, IFD0, Exif IFD, then the two names.
        let noteAt = 8 + (2 + 3 * 12 + 4) + (2 + 12 + 4) + make.utf8.count + 1 + model.utf8.count + 1
        var entries = pentaxEntries(big: true)
        let ifdSize = 2 + (entries.count + 1) * 12 + 4
        entries.append((0x0229, 2, 8, TIFFBytes.long(UInt32(noteAt + 6 + ifdSize), big: true)))
        let note = Array("AOC\0MM".utf8) + TIFFBytes.ifd(big: true, entries) + Array("7654321\0".utf8)
        let meta = PentaxMetadataReader.read(jpeg(withTIFF: tiff(big: false, make: make, model: model, note: note)))
        check(meta, model: model)
        XCTAssertEqual(meta?.serialNumber?.value, "7654321")
    }

    func testNoSerialWhenTheFileHasNone() {
        let note = Array("AOC\0MM".utf8) + pentaxIFD(big: true)
        let meta = PentaxMetadataReader.read(tiff(big: false, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX KP", note: note))
        XCTAssertTrue(meta?.serialNumber == nil)
    }

    func testOtherMakersHaveNoPentaxNotes() {
        let note = Array("Nikon\0\u{02}\u{10}\0\0".utf8) + [0, 0, 0, 0]
        let meta = PentaxMetadataReader.read(jpeg(withTIFF: tiff(big: true, make: "Some Maker", model: "Model X", note: note)))
        XCTAssertEqual(meta?.make, "Some Maker")
        XCTAssertNil(meta?.pentax)
    }

    func testDamagedFilesDoNotCrash() {
        XCTAssertNil(PentaxMetadataReader.read([]))
        XCTAssertNil(PentaxMetadataReader.read([0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF]))
        let whole = tiff(big: false, make: "RICOH IMAGING COMPANY, LTD.", model: "PENTAX K-1",
                         note: Array("AOC\0II".utf8) + pentaxIFD(big: false))
        for cut in stride(from: 0, to: whole.count, by: 7) {
            _ = PentaxMetadataReader.read(Array(whole.prefix(cut)))
        }
    }

    func testShutterCountFormulaIsItsOwnInverse() {
        XCTAssertEqual(PentaxMetadataReader.decodeShutterCount(raw: rawCount, date: noteDate, time: noteTime), 12345)
        XCTAssertNil(PentaxMetadataReader.decodeShutterCount(raw: [1, 2], date: noteDate, time: noteTime))
    }
}

final class LiveViewAnalysisTests: XCTestCase {
    private func image(width: Int, height: Int, _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(width * height * 4)
        for y in 0..<height { for x in 0..<width { let p = pixel(x, y); out += [p.0, p.1, p.2, 255] } }
        return out
    }

    func testHistogramAndClipping() {
        // Left half white, right half black, 10 × 4.
        let rgba = image(width: 10, height: 4) { x, _ in x < 5 ? (255, 255, 255) : (0, 0, 0) }
        let h = Histogram.compute(rgba: rgba, width: 10, height: 4)
        XCTAssertEqual(h.pixelCount, 40)
        XCTAssertEqual(h.luma[255], 20)
        XCTAssertEqual(h.luma[0], 20)
        XCTAssertEqual(h.red[255], 20)
        XCTAssertEqual(h.clippedHighlights, 0.5)
        XCTAssertEqual(h.clippedShadows, 0.5)
        XCTAssertEqual(Histogram.compute(rgba: rgba, width: 10, height: 4, step: 2).pixelCount, 10)
        XCTAssertEqual(Histogram.compute(rgba: [1, 2, 3], width: 10, height: 4).pixelCount, 0)
    }

    func testPeakingMarksSharpEdgesOnly() {
        let w = 40, h = 20
        let sharp = image(width: w, height: h) { x, _ in x < 20 ? (230, 230, 230) : (20, 20, 20) }
        // The same step spread over 20 pixels.
        let soft = image(width: w, height: h) { x, _ in
            let v = UInt8(max(20, min(230, 230 - (x - 10) * 11)))
            return (v, v, v)
        }
        let threshold = FocusPeaking.Level.medium.threshold
        let sharpMask = FocusPeaking.mask(luma: FocusPeaking.luma(rgba: sharp, width: w, height: h), width: w, height: h, threshold: threshold)
        let softMask = FocusPeaking.mask(luma: FocusPeaking.luma(rgba: soft, width: w, height: h), width: w, height: h, threshold: threshold)
        XCTAssertTrue(FocusPeaking.coverage(sharpMask) > 0.02)
        XCTAssertEqual(FocusPeaking.coverage(softMask), 0)
        XCTAssertEqual(sharpMask[0], 0, "the border is never marked")
        XCTAssertEqual(sharpMask[5 * w + 19], 255)
        XCTAssertEqual(sharpMask[5 * w + 5], 0)
        XCTAssertTrue(FocusPeaking.Level.high.threshold < FocusPeaking.Level.low.threshold)
    }

    func testFocusCheckCropStaysInside() {
        let centre = FocusCheckCrop.rect(point: (0.5, 0.5), imageWidth: 7360, imageHeight: 4912, cropWidth: 720, cropHeight: 480)
        XCTAssertEqual(centre.x, 3320); XCTAssertEqual(centre.y, 2216)
        XCTAssertEqual(centre.width, 720); XCTAssertEqual(centre.height, 480)
        let corner = FocusCheckCrop.rect(point: (1, 0), imageWidth: 7360, imageHeight: 4912, cropWidth: 720, cropHeight: 480)
        XCTAssertEqual(corner.x, 7360 - 720); XCTAssertEqual(corner.y, 0)
        let outside = FocusCheckCrop.rect(point: (-3, 9), imageWidth: 7360, imageHeight: 4912, cropWidth: 720, cropHeight: 480)
        XCTAssertEqual(outside.x, 0); XCTAssertEqual(outside.y, 4912 - 480)
        let small = FocusCheckCrop.rect(point: (0.5, 0.5), imageWidth: 300, imageHeight: 200, cropWidth: 720, cropHeight: 480)
        XCTAssertEqual(small.x, 0); XCTAssertEqual(small.width, 300); XCTAssertEqual(small.height, 200)
    }
}
