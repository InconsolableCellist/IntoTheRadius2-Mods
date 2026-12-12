#!/usr/bin/env python3
"""Minimal OpenEXR reader for the files UE's ExportRenderTarget writes for float
render targets (half floats, ZIP compression, channels A B G R), to PNG.

usage: exr_to_png.py <in.exr|.png> <out.png> [--linear]
(UE names the file .png whatever its format.)
"""
import struct
import sys
import zlib

from PIL import Image


def read(path):
    d = open(path, "rb").read()
    assert d[:4] == b"v/1\x01", "not an EXR file"
    p, hdr = 8, {}
    while d[p] != 0:
        e = d.index(b"\0", p); name = d[p:e].decode(); p = e + 1
        e = d.index(b"\0", p); p = e + 1
        sz = struct.unpack("<i", d[p:p + 4])[0]; p += 4
        hdr[name] = d[p:p + sz]; p += sz
    p += 1
    chans, q, cl = [], 0, hdr["channels"]
    while cl[q] != 0:
        e = cl.index(b"\0", q); n = cl[q:e].decode(); q = e + 1
        ptype = struct.unpack("<i", cl[q:q + 4])[0]; q += 16
        chans.append((n, ptype))
    x0, y0, x1, y1 = struct.unpack("<4i", hdr["dataWindow"])
    w, h = x1 - x0 + 1, y1 - y0 + 1
    comp = hdr["compression"][0]
    lines = {0: 1, 2: 1, 3: 16}[comp]
    nchunks = (h + lines - 1) // lines
    offs = struct.unpack(f"<{nchunks}Q", d[p:p + 8 * nchunks])
    size = {1: 2, 2: 4, 0: 4}
    img = {n: [[0.0] * w for _ in range(h)] for n, _ in chans}
    for off in offs:
        y, n = struct.unpack("<ii", d[off:off + 8])
        raw = d[off + 8:off + 8 + n]
        nl = min(lines, y1 + 1 - y)
        expect = sum(size[t] for _, t in chans) * w * nl
        if comp and len(raw) < expect:
            t = bytearray(zlib.decompress(raw))
            for i in range(1, len(t)):
                t[i] = (t[i - 1] + t[i] - 128) & 0xFF
            half = (len(t) + 1) // 2
            out = bytearray(len(t))
            out[0::2] = t[:half]
            out[1::2] = t[half:]
            raw = bytes(out)
        q = 0
        for yy in range(nl):
            for name, t in chans:
                fmt = {1: "e", 2: "f"}[t]
                vals = struct.unpack(f"<{w}{fmt}", raw[q:q + size[t] * w]); q += size[t] * w
                img[name][y - y0 + yy] = vals
    return w, h, img


def main():
    w, h, img = read(sys.argv[1])
    linear = "--linear" in sys.argv

    def enc(v):
        v = max(0.0, min(1.0, v))
        return int(round(255 * (v if linear else v ** (1 / 2.2))))
    out = Image.new("RGBA", (w, h))
    px = out.load()
    for y in range(h):
        for x in range(w):
            px[x, y] = (enc(img["R"][y][x]), enc(img["G"][y][x]), enc(img["B"][y][x]), int(round(255 * max(0.0, min(1.0, img["A"][y][x])))))
    out.save(sys.argv[2])


if __name__ == "__main__":
    main()
