#!/usr/bin/env python3
"""Writes small made-up DNG files for the build to test RAW rendering with.

  make-test-dng.py dark OUT.dng   a dark frame: black level plus a little
                                  noise, with 40 hot pixels
  make-test-dng.py grey OUT.dng   an even mid-grey frame

Plain 16-bit Bayer data (RGGB), uncompressed, with the DNG tags LibRaw needs.
"""
import random
import struct
import sys

W, H = 640, 426
BLACK, WHITE = 512, 16383


def pixels(kind):
    rnd = random.Random(7)
    data = [0] * (W * H)
    for i in range(W * H):
        if kind == 'dark':
            v = BLACK + rnd.gauss(0, 24)  # about ISO 1600 on a long exposure
        else:
            v = BLACK + (WHITE - BLACK) * 0.18 + rnd.gauss(0, 20)
        data[i] = max(0, min(WHITE, int(round(v))))
    if kind == 'dark':
        for _ in range(40):
            x, y = rnd.randrange(8, W - 8), rnd.randrange(8, H - 8)
            data[y * W + x] = 9000
    return struct.pack('<%dH' % (W * H), *data)


def write(path, kind):
    image = pixels(kind)
    entries = []  # (tag, type, count, value bytes)

    def short(tag, *v): entries.append((tag, 3, len(v), struct.pack('<%dH' % len(v), *v)))
    def long_(tag, *v): entries.append((tag, 4, len(v), struct.pack('<%dI' % len(v), *v)))
    def byte(tag, *v): entries.append((tag, 1, len(v), bytes(v)))
    def ascii(tag, s): b = s.encode() + b'\0'; entries.append((tag, 2, len(b), b))
    def rational(tag, *v): entries.append((tag, 5, len(v), b''.join(struct.pack('<II', int(round(x * 10000)), 10000) for x in v)))
    def srational(tag, *v): entries.append((tag, 10, len(v), b''.join(struct.pack('<ii', int(round(x * 10000)), 10000) for x in v)))

    long_(254, 0)                      # NewSubFileType: main image
    long_(256, W); long_(257, H)
    short(258, 16)                     # BitsPerSample
    short(259, 1)                      # no compression
    short(262, 32803)                  # CFA
    ascii(271, 'PENTAX'); ascii(272, 'PENTAX Test')
    long_(273, 0)                      # StripOffsets, filled in below
    short(274, 1)                      # Orientation
    short(277, 1)                      # SamplesPerPixel
    long_(278, H)                      # RowsPerStrip
    long_(279, len(image))             # StripByteCounts
    short(284, 1)                      # PlanarConfiguration
    short(33421, 2, 2)                 # CFARepeatPatternDim
    byte(33422, 0, 1, 1, 2)            # CFAPattern RGGB
    rational(33434, 30.0)              # ExposureTime 30 s
    short(34855, 100)                  # ISO
    byte(50706, 1, 4, 0, 0)            # DNGVersion
    byte(50707, 1, 1, 0, 0)            # DNGBackwardVersion
    ascii(50708, 'PENTAX Test')        # UniqueCameraModel
    long_(50714, BLACK)                # BlackLevel
    long_(50717, WHITE)                # WhiteLevel
    srational(50721, 0.82, -0.22, -0.09, -0.38, 1.18, 0.22, -0.07, 0.19, 0.62)  # ColorMatrix1
    rational(50728, 0.48, 1.0, 0.68)   # AsShotNeutral
    srational(50730, 0.7)              # BaselineExposure, as Pentax DNGs have
    short(50778, 21)                   # CalibrationIlluminant1 D65

    entries.sort(key=lambda e: e[0])
    ifd_offset = 8
    ifd_size = 2 + 12 * len(entries) + 4
    extra_offset = ifd_offset + ifd_size
    extra = b''
    blob = []
    strip_index = None
    for n, (tag, typ, count, value) in enumerate(entries):
        if tag == 273:
            strip_index = n
        if len(value) <= 4:
            blob.append(struct.pack('<HHI', tag, typ, count) + value.ljust(4, b'\0'))
        else:
            if len(extra) % 2: extra += b'\0'
            blob.append(struct.pack('<HHII', tag, typ, count, extra_offset + len(extra)))
            extra += value
    image_offset = extra_offset + len(extra)
    image_offset += image_offset % 2
    blob[strip_index] = struct.pack('<HHII', 273, 4, 1, image_offset)
    out = b'II*\0' + struct.pack('<I', ifd_offset)
    out += struct.pack('<H', len(entries)) + b''.join(blob) + struct.pack('<I', 0)
    out += extra
    out = out.ljust(image_offset, b'\0') + image
    with open(path, 'wb') as f:
        f.write(out)


if __name__ == '__main__':
    if len(sys.argv) != 3 or sys.argv[1] not in ('dark', 'grey'):
        sys.exit(__doc__)
    write(sys.argv[2], sys.argv[1])
