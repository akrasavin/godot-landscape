"""Writes heights_16.png: 64 x 64, 16-bit grey, value x * 1000 + z, all PNG filters."""
import os, struct, zlib

SIZE = 64
rows = [b"".join(struct.pack(">H", x * 1000 + z) for x in range(SIZE)) for z in range(SIZE)]


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if pa <= pb and pa <= pc else b if pb <= pc else c


out = bytearray()
for z, row in enumerate(rows):
    up = rows[z - 1] if z else bytes(len(row))
    kind = z % 5
    out.append(kind)
    for i, value in enumerate(row):
        a = row[i - 2] if i >= 2 else 0
        b = up[i]
        c = up[i - 2] if i >= 2 else 0
        guess = (0, a, b, (a + b) // 2, paeth(a, b, c))[kind]
        out.append((value - guess) & 255)


def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))


packed = zlib.compress(bytes(out))
half = len(packed) // 2
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "heights_16.png"), "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n")
    f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 16, 0, 0, 0, 0)))
    # Two IDAT chunks, because real files are split as well.
    f.write(chunk(b"IDAT", packed[:half]) + chunk(b"IDAT", packed[half:]) + chunk(b"IEND", b""))
