#!/usr/bin/env python3
"""Draws the app icon as the Mac's scripts/make-icon.swift does, into a
Windows .ico file. Run: python3 scripts/make-icon.py app/PentaxUtility/Assets/PentaxUtility.ico"""
import sys
from PIL import Image, ImageDraw


def bezier(p0, p1, p2, p3, steps=64):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1 - t
        x = u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0]
        y = u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1]
        pts.append((x, y))
    return pts


def render(px):
    scale = 4  # draw large, then shrink, for smooth edges
    s = px * scale
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    flip = lambda x, y: (x, s - y)  # AppKit measures from the bottom
    inset = s * 0.1
    # Body with a vertical gradient from 0.24 at the top to 0.04 at the bottom.
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).rounded_rectangle([inset, inset, s - inset, s - inset], radius=s * 0.18, fill=255)
    gradient = Image.new("RGBA", (s, s))
    gd = ImageDraw.Draw(gradient)
    for y in range(s):
        t = y / max(1, s - 1)
        v = int(255 * (0.24 + (0.04 - 0.24) * t))
        gd.line([(0, y), (s, y)], fill=(v, v, v, 255))
    img.paste(gradient, (0, 0), mask)

    def circle(cx, cy, r, color):
        x, y = flip(cx, cy)
        d.ellipse([x - r, y - r, x + r, y + r], fill=color)

    c = (s / 2, s / 2)
    circle(c[0], c[1], s * 0.27, (199, 199, 199, 255))
    circle(c[0], c[1], s * 0.225, (18, 18, 18, 255))
    circle(c[0], c[1], s * 0.14, (26, 117, 102, 255))
    highlight = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    hx, hy = flip(c[0] - s * 0.05, c[1] + s * 0.05)
    r = s * 0.035
    ImageDraw.Draw(highlight).ellipse([hx - r, hy - r, hx + r, hy + r], fill=(255, 255, 255, 140))
    img = Image.alpha_composite(img, highlight)
    d = ImageDraw.Draw(img)

    pts = bezier((c[0], c[1] - s * 0.27), (c[0], s * 0.10), (s * 0.70, s * 0.16), (s * 0.80, s * 0.02), steps=600)
    pts = [flip(x, y) for x, y in pts]
    half = s * 0.035 / 2
    for x, y in pts:  # a round brush along the curve
        d.ellipse([x - half, y - half, x + half, y + half], fill=(217, 217, 217, 255))

    rx, ry = flip(s * 0.74, s * 0.74)
    r = s * 0.045
    d.ellipse([rx - r, ry - r, rx + r, ry + r], fill=(235, 56, 41, 255))
    return img.resize((px, px), Image.LANCZOS)


out = sys.argv[1] if len(sys.argv) > 1 else "PentaxUtility.ico"
sizes = [16, 24, 32, 48, 64, 128, 256]
big = render(256)
big.save(out, format="ICO", sizes=[(n, n) for n in sizes], append_images=[render(n) for n in sizes[:-1]])
render(512).save(out.rsplit(".", 1)[0] + ".png")
