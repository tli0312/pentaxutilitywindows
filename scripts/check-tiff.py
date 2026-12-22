#!/usr/bin/env python3
"""Checks a TIFF from `pentaxcli tifftest` with tifffile, a reader independent
of the app: 16-bit RGB, every value as written, and an sRGB ICC profile.

  python scripts/check-tiff.py test.tif     (needs tifffile and imagecodecs)
"""
import sys

import numpy as np
import tifffile

W, H = 64, 48
with tifffile.TiffFile(sys.argv[1]) as tif:
    page = tif.pages[0]
    image = page.asarray()
    icc = page.tags.get(34675)
    print(f"shape {image.shape}, {image.dtype}, compression {page.compression.name}, "
          f"predictor {page.predictor.name}, ICC profile {len(icc.value) if icc else 0} bytes")
x = np.arange(W)[None, :]
y = np.arange(H)[:, None]
r = ((x * 1031 + y * 17) & 0xFFFF).astype(np.uint16)
expected = np.stack([r, r ^ 0x5555, 65535 - r], axis=-1)
problems = []
if image.dtype != np.uint16:
    problems.append(f"values are {image.dtype}, not 16-bit")
if image.shape != (H, W, 3):
    problems.append(f"shape is {image.shape}, not {(H, W, 3)}")
elif not np.array_equal(image, expected):
    problems.append(f"{int(np.sum(image != expected))} values differ from what was written")
if not icc or b"sRGB" not in bytes(icc.value):
    problems.append("no sRGB colour profile")
if problems:
    sys.exit("TIFF check failed: " + "; ".join(problems))
print("TIFF check passed")
