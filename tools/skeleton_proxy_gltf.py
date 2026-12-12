#!/usr/bin/env python3
"""Stand-in for the game's body skeleton, for authoring IK rigs in our editor.

The runtime retargeter (Retarget Pose From Mesh) reads the game body's live
pose by bone name, so the source IK rig only has to be authored against a mesh
with the same bone names and reference pose. This writes such a mesh: one
small tetrahedron per bone, fully weighted to it, from the skeleton dump the
ItR2Avatar mod writes (dump=1). Neither the dump nor the output belongs in the
repo; both stay under C:\\dev\\itr2-mod.

usage: skeleton_proxy_gltf.py <skel-body-ref.txt> <out.glb>
"""
import json
import os
import struct
import sys
from array import array

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rig  # noqa: E402


def read_dump(path):
    bones = []
    for line in open(path, encoding="utf-8", errors="replace"):
        if line.startswith("#"):
            continue
        parts = [p.split() for p in line.split("|")]
        if len(parts) < 3 or len(parts[0]) < 3:
            continue
        bones.append((parts[0][1], parts[0][2], [float(x) for x in parts[1][:3]], [float(x) for x in parts[2][:4]]))
    return bones


def main():
    src, dst = sys.argv[1], sys.argv[2]
    bones = read_dump(src)
    index = {b[0]: i for i, b in enumerate(bones)}
    we = [rig.trs(t, q) for _, _, t, q in bones]          # UE component space, cm
    wg = [rig.conj(rig.E2G, m) for m in we]               # glTF space, m
    gl = {"asset": {"version": "2.0", "generator": "ItR2-Mods skeleton_proxy_gltf"}, "scene": 0,
          "scenes": [{"nodes": [0]}], "nodes": [], "meshes": [], "skins": [], "materials": [{"name": "Proxy"}],
          "accessors": [], "bufferViews": [], "buffers": []}
    blob = bytearray()

    def acc(data, ctype, count, typ, target=None, mn=None, mx=None):
        while len(blob) % 4:
            blob.append(0)
        bv = {"buffer": 0, "byteOffset": len(blob), "byteLength": len(data)}
        if target:
            bv["target"] = target
        blob.extend(data)
        gl["bufferViews"].append(bv)
        a = {"bufferView": len(gl["bufferViews"]) - 1, "componentType": ctype, "count": count, "type": typ}
        if mn is not None:
            a["min"], a["max"] = mn, mx
        gl["accessors"].append(a)
        return len(gl["accessors"]) - 1

    for i, (name, parent, _, _) in enumerate(bones):
        p = index.get(parent, -1)
        local = wg[i] if p < 0 else rig.mul(rig.inv(wg[p]), wg[i])
        t, q, _ = rig.decompose(local)
        gl["nodes"].append({"name": name, "translation": t, "rotation": q})
        if p >= 0:
            gl["nodes"][p].setdefault("children", []).append(i)
    if index.get(bones[0][1], -1) >= 0:
        raise SystemExit("first bone must be the root")

    # One tetrahedron (1 cm) per bone at the bone's bind position.
    P, J, W, I = array("f"), array("H"), array("f"), array("I")
    s = 0.01
    for i in range(len(bones)):
        x, y, z = wg[i][0][3], wg[i][1][3], wg[i][2][3]
        base = len(P) // 3
        for d in ((0, 0, 0), (s, 0, 0), (0, s, 0), (0, 0, s)):
            P.extend((x + d[0], y + d[1], z + d[2]))
            J.extend((i, 0, 0, 0)); W.extend((1.0, 0.0, 0.0, 0.0))
        I.extend((base, base + 2, base + 1, base, base + 1, base + 3, base, base + 3, base + 2, base + 1, base + 2, base + 3))
    vc = len(P) // 3
    mn = [min(P[k::3]) for k in range(3)]; mx = [max(P[k::3]) for k in range(3)]
    attrs = {"POSITION": acc(P.tobytes(), 5126, vc, "VEC3", 34962, mn, mx),
             "JOINTS_0": acc(J.tobytes(), 5123, vc, "VEC4", 34962),
             "WEIGHTS_0": acc(W.tobytes(), 5126, vc, "VEC4", 34962)}
    ibm = array("f")
    for i in range(len(bones)):
        im = rig.inv(wg[i])
        ibm.extend([im[r][c] for c in range(4) for r in range(4)])
    gl["skins"].append({"name": "GameBodyProxy_skin", "joints": list(range(len(bones))),
                        "inverseBindMatrices": acc(ibm.tobytes(), 5126, len(bones), "MAT4")})
    gl["meshes"].append({"name": "GameBodyProxy", "primitives": [
        {"attributes": attrs, "indices": acc(I.tobytes(), 5125, len(I), "SCALAR", 34963), "material": 0}]})
    gl["nodes"].append({"name": "GameBodyProxy_mesh", "mesh": 0, "skin": 0})
    gl["nodes"][0].setdefault("children", []).append(len(gl["nodes"]) - 1)

    gl["buffers"].append({"byteLength": len(blob)})
    js = json.dumps(gl).encode("utf-8")
    while len(js) % 4:
        js += b" "
    out = bytearray(b"glTF" + struct.pack("<II", 2, 12 + 8 + len(js) + 8 + len(blob)))
    out += struct.pack("<I", len(js)) + b"JSON" + js
    out += struct.pack("<I", len(blob)) + b"BIN\0" + blob
    open(dst, "wb").write(out)
    print(f"wrote {dst}: {len(bones)} bones, {vc} verts")


if __name__ == "__main__":
    main()
