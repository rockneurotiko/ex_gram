"""Sticker image files from the standard library only.

png(): 512x512 RGBA static sticker (a filled circle on a transparent background).
webp(): 512x512 lossless WebP of one solid colour (a VP8L stream whose five prefix codes hold
a single symbol each, so the pixel data is empty).
"""
import struct
import zlib


def png(path, rgb=(220, 40, 40), size=512):
    r = size // 2 - 8
    c = size // 2
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            inside = (x - c) ** 2 + (y - c) ** 2 <= r * r
            row += bytes(rgb) + b"\xff" if inside else b"\0\0\0\0"
        rows.append(bytes(row))

    def chunk(tag, data):
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(data)
    return path


class _Bits:
    def __init__(self):
        self.v, self.n = 0, 0

    def put(self, value, nbits):
        self.v |= value << self.n
        self.n += nbits

    def bytes(self):
        return self.v.to_bytes((self.n + 7) // 8, "little")


def webp(path, rgb=(40, 120, 220), size=512):
    b = _Bits()
    b.put(0x2F, 8)           # VP8L signature
    b.put(size - 1, 14)      # width - 1
    b.put(size - 1, 14)      # height - 1
    b.put(1, 1)              # alpha used
    b.put(0, 3)              # version
    b.put(0, 1)              # no transform
    b.put(0, 1)              # no colour cache
    b.put(0, 1)              # no meta prefix codes
    r, g, bl = rgb
    for sym in (g, r, bl, 255, 0):  # green, red, blue, alpha, distance: simple one-symbol codes
        b.put(1, 1)          # simple code
        b.put(0, 1)          # one symbol
        b.put(1, 1)          # symbol uses 8 bits
        b.put(sym, 8)
    payload = b.bytes()
    if len(payload) % 2:
        payload += b"\0"
    vp8l = b"VP8L" + struct.pack("<I", len(payload)) + payload
    data = b"RIFF" + struct.pack("<I", 4 + len(vp8l)) + b"WEBP" + vp8l
    with open(path, "wb") as f:
        f.write(data)
    return path
