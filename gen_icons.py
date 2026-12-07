#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate DocCompare app icon (PNG + multi-resolution ICNS) using only the standard library."""

import os
import struct
import zlib

SIZE = 1024
OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'DocCompare')

# ---------- tiny raster canvas ----------

class Canvas:
    def __init__(self, size):
        self.size = size
        self.px = bytearray(size * size * 4)

    def blend(self, x, y, color, alpha=1.0):
        if x < 0 or y < 0 or x >= self.size or y >= self.size or alpha <= 0:
            return
        a = min(1.0, alpha)
        i = (y * self.size + x) * 4
        if a >= 1.0:
            self.px[i] = color[0]
            self.px[i + 1] = color[1]
            self.px[i + 2] = color[2]
            self.px[i + 3] = 255
        else:
            ia = 1.0 - a
            self.px[i] = int(self.px[i] * ia + color[0] * a)
            self.px[i + 1] = int(self.px[i + 1] * ia + color[1] * a)
            self.px[i + 2] = int(self.px[i + 2] * ia + color[2] * a)
            self.px[i + 3] = max(self.px[i + 3], int(255 * a))

    def gradient(self, top_left, bottom_right):
        n = self.size - 1
        for y in range(self.size):
            t = y / n
            for x in range(self.size):
                s = x / n
                u = (s + t) / 2
                c = tuple(int(top_left[k] + (bottom_right[k] - top_left[k]) * u) for k in range(3))
                self.blend(x, y, c)

    def round_rect(self, x0, y0, x1, y1, radius, color, alpha=1.0):
        r = min(radius, (x1 - x0) / 2, (y1 - y0) / 2)
        for y in range(max(0, int(y0)), min(self.size, int(y1 + 1))):
            for x in range(max(0, int(x0)), min(self.size, int(x1 + 1))):
                dx = max(x0 + r - x, 0, x - (x1 - r))
                dy = max(y0 + r - y, 0, y - (y1 - r))
                if dx * dx + dy * dy <= r * r:
                    self.blend(x, y, color, alpha)

    def circle(self, cx, cy, radius, color, alpha=1.0):
        r2 = radius * radius
        for y in range(max(0, int(cy - radius)), min(self.size, int(cy + radius + 1))):
            for x in range(max(0, int(cx - radius)), min(self.size, int(cx + radius + 1))):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r2:
                    self.blend(x, y, color, alpha)


# ---------- PNG / ICNS encoding ----------

def write_png(path, canvas):
    w = h = canvas.size
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw.extend(canvas.px[y * w * 4:(y + 1) * w * 4])

    def chunk(tag, data):
        return (struct.pack('>I', len(data)) + tag + data
                + struct.pack('>I', zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b'\x89PNG\r\n\x1a\n'
    png += chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(raw), 9))
    png += chunk(b'IEND', b'')
    with open(path, 'wb') as f:
        f.write(png)


def downscale(canvas, target):
    """Box-filter RGBA downscale."""
    src = canvas.size
    factor = src // target
    out = bytearray(target * target * 4)
    for y in range(target):
        for x in range(target):
            rs = gs = bs = as_ = 0
            for dy in range(factor):
                row = ((y * factor + dy) * src + x * factor) * 4
                for dx in range(factor):
                    i = row + dx * 4
                    rs += canvas.px[i]
                    gs += canvas.px[i + 1]
                    bs += canvas.px[i + 2]
                    as_ += canvas.px[i + 3]
            n = factor * factor
            o = (y * target + x) * 4
            out[o] = rs // n
            out[o + 1] = gs // n
            out[o + 2] = bs // n
            out[o + 3] = as_ // n
    return out


def encode_icns(canvas, path):
    cache = {}

    def png_for(size):
        if size not in cache:
            tmp = Canvas(size)
            tmp.px = downscale(canvas, size)
            p = os.path.join(OUT_DIR, '.icns_tmp_%d.png' % size)
            write_png(p, tmp)
            cache[size] = open(p, 'rb').read()
            os.remove(p)
        return cache[size]

    # type code -> pixel size (PNG-encoded entries, modern macOS)
    entries = [
        (b'ic04', 16), (b'ic05', 32), (b'ic11', 64), (b'ic07', 128),
        (b'ic12', 128), (b'ic08', 256), (b'ic13', 512), (b'ic09', 512),
        (b'ic10', 1024), (b'ic14', 1024),
    ]
    body = bytearray()
    for tag, size in entries:
        data = png_for(size)
        body += tag + struct.pack('>I', len(data) + 8) + data
    icns = b'icns' + struct.pack('>I', len(body) + 8) + bytes(body)
    with open(path, 'wb') as f:
        f.write(icns)


# ---------- artwork ----------

def draw_icon():
    c = Canvas(SIZE)

    # Deep blue gradient background
    c.gradient((46, 64, 112), (13, 21, 42))

    # Soft decorative glows
    c.circle(190, 190, 250, (120, 180, 255), 0.10)
    c.circle(880, 900, 300, (72, 224, 204), 0.09)

    # Document card geometry
    card_w, card_h = 292, 508
    top = 258
    left_x, right_x = 172, 560
    radius = 26

    # Shadows
    c.round_rect(left_x + 8, top + 14, left_x + card_w + 8, top + card_h + 14,
                 radius, (0, 0, 0), 0.30)
    c.round_rect(right_x + 8, top + 14, right_x + card_w + 8, top + card_h + 14,
                 radius, (0, 0, 0), 0.30)

    # Cards
    card = (250, 252, 255)
    c.round_rect(left_x, top, left_x + card_w, top + card_h, radius, card)
    c.round_rect(right_x, top, right_x + card_w, top + card_h, radius, card)

    # Card header accent bar
    c.round_rect(left_x + 28, top + 34, left_x + 108, top + 46, 6, (96, 124, 176))
    c.round_rect(right_x + 28, top + 34, right_x + 108, top + 46, 6, (96, 124, 176))

    # Text lines: (y offset, width, color)
    line_h = 15
    lines = [
        (96, 218, (198, 208, 226)),
        (158, 234, (198, 208, 226)),
        (220, 206, (240, 96, 96)),    # highlighted difference on the left
        (282, 228, (198, 208, 226)),
        (344, 184, (198, 208, 226)),
        (406, 216, (198, 208, 226)),
    ]
    for x0 in (left_x, right_x):
        for idx, (dy, width, color) in enumerate(lines):
            col = color
            if x0 == right_x and idx == 2:
                col = (62, 194, 126)  # matching difference on the right
            c.round_rect(x0 + 28, top + dy, x0 + 28 + width, top + dy + line_h,
                         7, col)

    # Center split seam with glow
    seam_x = 512
    for half_width, alpha in ((22, 0.10), (13, 0.18), (5, 0.95)):
        c.round_rect(seam_x - half_width, top + 26, seam_x + half_width,
                     top + card_h - 26, half_width, (110, 232, 220), alpha)

    # Small diamond marker at the center of the seam
    cx, cy = seam_x, top + card_h // 2
    for y in range(cy - 16, cy + 17):
        for x in range(cx - 16, cx + 17):
            if abs(x - cx) + abs(y - cy) <= 16:
                c.blend(x, y, (255, 255, 255))

    return c


if __name__ == '__main__':
    icon = draw_icon()
    png_path = os.path.join(OUT_DIR, 'AppIcon.png')
    icns_path = os.path.join(OUT_DIR, 'AppIcon.icns')
    write_png(png_path, icon)
    encode_icns(icon, icns_path)
    print('generated:', png_path, os.path.getsize(png_path), 'bytes')
    print('generated:', icns_path, os.path.getsize(icns_path), 'bytes')
