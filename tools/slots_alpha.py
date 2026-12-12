#!/usr/bin/env python3
"""Adds a blend mode column to an avatar's slots file: OPAQUE, MASK or BLEND.

The mod draws every slot through a game material, which is opaque, so hair
cards (alpha-cut strands) show as solid sheets and glass layers (eye lenses)
hide what is behind them. This tells the mod which slots need the game's
masked hair material or must be hidden.

A slot is MASK or BLEND if the source material says so, or MASK if its
texture is cut out: more than 5% of its pixels below half alpha (Unity
shaders often alpha-test without saying so in the material).

usage: slots_alpha.py <avatar.glb> <avatar.slots.txt>   (rewrites the slots file)
"""
import io
import json
import re
import struct
import sys

from PIL import Image


def main():
    glb, slots_path = sys.argv[1], sys.argv[2]
    d = open(glb, "rb").read()
    jl = struct.unpack("<I", d[12:16])[0]
    js = json.loads(d[20:20 + jl])
    b0 = 20 + jl + 8
    mode = {}
    for m in js.get("materials", []):
        a = m.get("alphaMode", "OPAQUE")
        tex = m.get("pbrMetallicRoughness", {}).get("baseColorTexture")
        if a == "OPAQUE" and tex is not None:
            img = js["images"][js["textures"][tex["index"]]["source"]]
            bv = js["bufferViews"][img["bufferView"]]
            off = b0 + bv.get("byteOffset", 0)
            im = Image.open(io.BytesIO(d[off:off + bv["byteLength"]]))
            if im.mode in ("RGBA", "LA"):
                alpha = im.getchannel("A")
                alpha.thumbnail((256, 256))
                h = alpha.histogram()
                cut = sum(h[:128]) / max(1, sum(h))
                if cut > 0.05:
                    a = "MASK"
                print(f"{m['name']}: {cut:.1%} of texels below half alpha")
        key = re.sub(r"[^A-Za-z0-9_]", "_", m["name"])
        mode[key] = a
    out = []
    for line in open(slots_path, encoding="utf-8"):
        parts = line.split()
        if line.startswith("#") or len(parts) < 3:
            out.append(line.rstrip("\n"))
            continue
        out.append(" ".join(parts[:3] + [mode.get(parts[1], "OPAQUE")]))
        print(f"slot {parts[0]} {parts[1]}: {mode.get(parts[1], 'OPAQUE')}")
    open(slots_path, "w", encoding="utf-8").write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
