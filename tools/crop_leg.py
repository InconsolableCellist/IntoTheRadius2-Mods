"""Cut one lower leg (knee to toes) out of an avatar .glb, for the Stomper paw.

Keeps the whole skeleton and the skinned meshes' triangles whose vertices are mostly weighted
to the leg's lower bones (calf, foot, ball, toes), drops unskinned meshes, and adds a vertex
set of height bands, each with its own material slot named <material>_b<N> (0 = the paw), so
a mod can give each band its own opacity and fade the leg out toward the knee.
Usage: crop_leg.py <in.glb> <out.glb> [side=l] [min_weight=0.5] [bands=5]
"""
import json, struct, sys

src, dst = sys.argv[1], sys.argv[2]
side = (sys.argv[3] if len(sys.argv) > 3 else "l").lower()
min_w = float(sys.argv[4]) if len(sys.argv) > 4 else 0.5
bands = int(sys.argv[5]) if len(sys.argv) > 5 else 5

data = open(src, "rb").read()
jlen = struct.unpack_from("<I", data, 12)[0]
j = json.loads(data[20:20 + jlen])
blen = struct.unpack_from("<I", data, 20 + jlen)[0]
bin_ = data[28 + jlen:28 + jlen + blen]

FMT = {5126: ("f", 4), 5121: ("B", 1), 5123: ("H", 2), 5125: ("I", 4), 5120: ("b", 1), 5122: ("h", 2)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read(ai):
    a = j["accessors"][ai]
    bv = j["bufferViews"][a["bufferView"]]
    f, sz = FMT[a["componentType"]]
    n = NCOMP[a["type"]]
    stride = bv.get("byteStride") or sz * n
    base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    out = []
    for i in range(a["count"]):
        v = struct.unpack_from("<" + f * n, bin_, base + i * stride)
        if a.get("normalized"):
            mx = {5121: 255, 5123: 65535, 5120: 127, 5122: 32767}[a["componentType"]]
            v = tuple(x / mx for x in v)
        out.append(v if n > 1 else v[0])
    return out


skin = j["skins"][0]
jname = [j["nodes"][n].get("name", "") for n in skin["joints"]]
suffix_l, suffix_u = "_" + side, "_" + side.upper()
lower = {i for i, n in enumerate(jname)
         if n in ("calf" + suffix_l, "foot" + suffix_l, "ball" + suffix_l) or (n.startswith("Toe") and n.endswith(suffix_u))}
if not lower:
    sys.exit("no lower-leg bones found")

# Rest-pose height range of the kept part, for the alpha gradient (glTF is Y-up).
new_bin = bytearray()
new_acc, new_bv = [], []


def add(values, ctype, typ, normalized=False, target=None):
    f, sz = FMT[ctype]
    n = NCOMP[typ]
    while len(new_bin) % 4:
        new_bin.append(0)
    off = len(new_bin)
    for v in values:
        new_bin.extend(struct.pack("<" + f * n, *(v if n > 1 else (v,))))
    bv = {"buffer": 0, "byteOffset": off, "byteLength": len(new_bin) - off}
    if target:
        bv["target"] = target
    new_bv.append(bv)
    acc = {"bufferView": len(new_bv) - 1, "componentType": ctype, "count": len(values), "type": typ}
    if normalized:
        acc["normalized"] = True
    if typ == "VEC3" and ctype == 5126:
        acc["min"] = [min(v[k] for v in values) for k in range(3)]
        acc["max"] = [max(v[k] for v in values) for k in range(3)]
    new_acc.append(acc)
    return len(new_acc) - 1


kept_prims = []  # (mesh index, primitive dict, vertex data)
for mi, m in enumerate(j["meshes"]):
    for p in m["primitives"]:
        at = p["attributes"]
        if "JOINTS_0" not in at:
            continue
        pos, joints, weights = read(at["POSITION"]), read(at["JOINTS_0"]), read(at["WEIGHTS_0"])
        legw = [sum(w for jj, w in zip(joints[i], weights[i]) if jj in lower) for i in range(len(pos))]
        idx = read(p["indices"])
        tris = [idx[k:k + 3] for k in range(0, len(idx), 3)]
        tris = [t for t in tris if all(legw[v] >= min_w for v in t)]
        if tris:
            kept_prims.append((mi, p, tris, pos))

ys = [kept[3][v][1] for kept in kept_prims for t in kept[2] for v in t]
y0, y1 = min(ys), max(ys)
print(f"kept {sum(len(k[2]) for k in kept_prims)} triangles in {len(kept_prims)} sections, height {y0:.3f}..{y1:.3f}")
fade_from = y0 + (y1 - y0) * 0.35  # solid up to a third of the way to the knee, then fading to 0 at the top

meshes, band_mats = {}, {}
for mi, p, tris, pos in kept_prims:
    at = p["attributes"]
    used = sorted({v for t in tris for v in t})
    remap = {v: i for i, v in enumerate(used)}
    attrs = {}
    for name, ai in at.items():
        vals = read(ai)
        a = j["accessors"][ai]
        ctype = a["componentType"]
        norm = a.get("normalized", False)
        vals = [vals[v] for v in used]
        if norm:  # re-pack normalised integers as they were
            mx = {5121: 255, 5123: 65535}[ctype]
            vals = [tuple(round(x * mx) for x in v) for v in vals]
        attrs[name] = add(vals, ctype, a["type"], norm, 34962)
    # split into height bands, each with its own copy of the material, so a mod can fade the
    # leg toward the knee one band at a time (band 0 is the paw, solid up to fade_from)
    by_band = {}
    for t in tris:
        y = sum(pos[v][1] for v in t) / 3
        b = 0 if y < fade_from else 1 + min(bands - 2, int((y - fade_from) / max(1e-6, y1 - fade_from) * (bands - 1)))
        by_band.setdefault(b, []).append(t)
    for b in sorted(by_band):
        ind = add([remap[v] for t in by_band[b] for v in t], 5125, "SCALAR", target=34963)
        prim = {"attributes": dict(attrs), "indices": ind, "mode": 4}
        if "material" in p:
            key = (p["material"], b)
            if key not in band_mats:
                m = json.loads(json.dumps(j["materials"][p["material"]]))
                m["name"] = m.get("name", "mat") + "_b%d" % b
                band_mats[key] = len(j["materials"]); j["materials"].append(m)
            prim["material"] = band_mats[key]
        meshes.setdefault(mi, []).append(prim)

# Rebuild the mesh list and the nodes that point at meshes.
order = sorted(meshes)
j["meshes"] = [{"name": j["meshes"][mi].get("name", "mesh") + "_paw", "primitives": meshes[mi]} for mi in order]
new_index = {mi: k for k, mi in enumerate(order)}
for nd in j["nodes"]:
    if "mesh" in nd:
        if nd["mesh"] in new_index:
            nd["mesh"] = new_index[nd["mesh"]]
        else:
            del nd["mesh"]
            nd.pop("skin", None)

# Images stay in the buffer: copy their views over unchanged.
for img in j.get("images", []):
    if "bufferView" in img:
        bv = j["bufferViews"][img["bufferView"]]
        raw = bin_[bv.get("byteOffset", 0):bv.get("byteOffset", 0) + bv["byteLength"]]
        while len(new_bin) % 4:
            new_bin.append(0)
        new_bv.append({"buffer": 0, "byteOffset": len(new_bin), "byteLength": len(raw)})
        new_bin.extend(raw)
        img["bufferView"] = len(new_bv) - 1
# Inverse bind matrices.
ibm = read(skin["inverseBindMatrices"])
skin["inverseBindMatrices"] = add(ibm, 5126, "MAT4")

j["accessors"], j["bufferViews"] = new_acc, new_bv
while len(new_bin) % 4:
    new_bin.append(0)
j["buffers"] = [{"byteLength": len(new_bin)}]
js = json.dumps(j, separators=(",", ":")).encode()
js += b" " * ((4 - len(js) % 4) % 4)
out = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(new_bin))
out += struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(new_bin), 0x004E4942) + bytes(new_bin)
open(dst, "wb").write(out)
print(f"wrote {dst}: {len(out)} bytes")
