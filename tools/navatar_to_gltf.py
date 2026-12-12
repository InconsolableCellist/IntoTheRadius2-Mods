"""navatar_to_gltf.py: convert a .navatar (format v1) into a binary glTF (.glb).

Used by the editor fallback pipeline (stage 0): the .glb is imported by
UnrealEditor-Cmd's Python (Interchange glTF), cooked and pakked. Writes the
node hierarchy, one skin per skinned renderer, one primitive per submesh with
POSITION/NORMAL/TEXCOORD_0/JOINTS_0/WEIGHTS_0, and one material per navatar
material (name and base colour only; textures go separately as DDS).

Unity is left-handed Y-up metres, glTF right-handed Y-up metres: X is
negated (positions, normals), quaternions become (x, -y, -z, w), matrices are
conjugated by diag(-1, 1, 1), and triangles are reversed.

usage: python -I navatar_to_gltf.py <in.navatar> <out.glb> [--blendshapes]
"""
import json
import struct
import sys
from array import array


class Bad(Exception):
    pass


class Cur:
    def __init__(self, d, p, n, where):
        self.d, self.p, self.e, self.where = d, p, p + n, where

    def need(self, n):
        if n < 0 or self.p + n > self.e:
            raise Bad(f"{self.where}: needs {n} bytes, {self.e - self.p} left")

    def i32(self):
        self.need(4); v = struct.unpack_from("<i", self.d, self.p)[0]; self.p += 4; return v

    def i64(self):
        self.need(8); v = struct.unpack_from("<q", self.d, self.p)[0]; self.p += 8; return v

    def f32(self):
        self.need(4); v = struct.unpack_from("<f", self.d, self.p)[0]; self.p += 4; return v

    def b(self):
        self.need(1); v = self.d[self.p] != 0; self.p += 1; return v

    def s(self):
        n = self.i32(); self.need(n); v = self.d[self.p:self.p + n].decode("utf-8"); self.p += n; return v

    def fixed(self, code, n):
        self.need(4 * n); a = array(code); a.frombytes(self.d[self.p:self.p + 4 * n]); self.p += 4 * n; return a

    def arr(self, code):
        n = self.i32()
        if n == -1:
            return None
        if n < 0:
            raise Bad(f"{self.where}: negative count")
        return self.fixed(code, n)

    def bytes_(self):
        n = self.i32()
        if n == -1:
            return None
        self.need(n); v = self.d[self.p:self.p + n]; self.p += n; return v

    def count(self, each):
        n = self.i32()
        if n < 0 or n * each > self.e - self.p:
            raise Bad(f"{self.where}: count {n} does not fit")
        return n


def read(path, blendshapes=False):
    d = open(path, "rb").read()
    if d[:8] != b"NAVATAR\0":
        raise Bad("not a navatar file")
    if struct.unpack_from("<i", d, 8)[0] != 1:
        raise Bad("format version is not 1")
    f = {"nodes": [], "humanoid": {}, "meshes": [], "textures": [], "materials": [], "renderers": []}
    r = Cur(d, 12, len(d) - 12, "file")
    idx = 0
    while r.p < r.e:
        r.need(4); tag = d[r.p:r.p + 4].decode("ascii"); r.p += 4
        n = r.i64(); r.need(n)
        c = Cur(d, r.p, n, f"chunk {idx} {tag}"); r.p += n; idx += 1
        if tag == "INFO":
            f["name"] = c.s(); c.s(); c.s(); c.s()
        elif tag == "HUMN":
            for _ in range(c.count(8)):
                k = c.s(); f["humanoid"][k] = c.i32()
        elif tag == "NODE":
            for _ in range(c.count(49)):
                f["nodes"].append(dict(name=c.s(), parent=c.i32(), pos=list(c.fixed("f", 3)), rot=list(c.fixed("f", 4)), scale=list(c.fixed("f", 3)), active=c.b()))
        elif tag == "MESH":
            m = dict(name=c.s(), vc=c.i32())
            m["pos"] = c.arr("f"); m["nrm"] = c.arr("f"); m["tan"] = c.arr("f"); m["uv"] = []
            for _ in range(4):
                dim = c.i32()
                m["uv"].append((dim, c.arr("f")) if dim else None)
            c.bytes_()
            m["bi"] = c.arr("i"); m["bw"] = c.arr("f"); m["bind"] = c.arr("f")
            m["subs"] = []
            for _ in range(c.count(8)):
                topo = c.i32(); m["subs"].append((topo, c.arr("i") or array("i")))
            c.fixed("f", 6)
            m["shapes"] = []
            for _ in range(c.count(8)):
                name = c.s(); frames = []
                for _ in range(c.count(20)):
                    frames.append((c.f32(), c.arr("i"), c.arr("f"), c.arr("f"), c.arr("f")))
                m["shapes"].append((name, frames))
            f["meshes"].append(m)
        elif tag == "TEXR":
            t = dict(name=c.s(), w=c.i32(), h=c.i32(), mips=c.i32(), fmt=c.s(), linear=c.b(), packing=c.s(), wrap=c.i32(), filter=c.i32(), aniso=c.i32(), note=c.s())
            t["data"] = c.bytes_()
            f["textures"].append(t)
        elif tag == "MATL":
            m = dict(name=c.s(), shader=c.s(), queue=c.i32())
            for _ in range(c.count(4)):
                c.s()
            for _ in range(c.count(48)):
                c.s(); c.i32(); c.fixed("f", 4); c.i32(); c.s(); c.fixed("f", 4)
            n_ = dict(rule=c.s(), base=c.i32(), baseST=list(c.fixed("f", 4)), baseColor=list(c.fixed("f", 4)), tint=c.b(),
                      normal=c.i32(), normalScale=c.f32(), emission=c.i32(), emissionColor=list(c.fixed("f", 4)),
                      alpha=c.i32(), cutoff=c.f32(), cull=c.i32(), notes=c.s())
            m["n"] = n_
            f["materials"].append(m)
        elif tag == "RNDR":
            for _ in range(c.count(16)):
                rd = dict(name=c.s(), skinned=c.b(), enabled=c.b(), node=c.i32(), mesh=c.i32())
                rd["bones"] = list(c.arr("i") or []); rd["root"] = c.i32(); rd["mats"] = list(c.arr("i") or []); c.arr("f"); c.fixed("f", 6)
                f["renderers"].append(rd)
        elif tag == "END ":
            break
    return f


DXGI = {"DXT1": 71, "DXT5": 77, "BC4": 80, "BC5": 83, "BC7": 98}


def texture_png(t):
    """Mip 0 of a navatar texture as PNG bytes (via Pillow's BCn decoder), flipped
    so row 0 is the top as glTF expects (Unity stores the bottom row first)."""
    import io
    from PIL import Image
    w, h, fmt, data = t["w"], t["h"], t["fmt"], t["data"]
    if fmt in DXGI:
        bw, bh = max(1, (w + 3) // 4), max(1, (h + 3) // 4)
        bsz = 8 if fmt in ("DXT1", "BC4") else 16
        mip0 = data[: bw * bh * bsz]
        hdr = struct.pack("<4sI", b"DDS ", 124)
        hdr += struct.pack("<IIIIII", 0x1 | 0x2 | 0x4 | 0x1000 | 0x80000, h, w, len(mip0), 0, 1)
        hdr += b"\0" * 44
        hdr += struct.pack("<II4sIIIII", 32, 0x4, b"DX10", 0, 0, 0, 0, 0)
        hdr += struct.pack("<IIIII", 0x1000, 0, 0, 0, 0)
        hdr += struct.pack("<IIIII", DXGI[fmt], 3, 0, 1, 0)
        img = Image.open(io.BytesIO(hdr + mip0))
        img.load()
    elif fmt in ("RGBA32", "ARGB32", "BGRA32", "RGB24", "R8", "Alpha8"):
        mode = {"RGBA32": ("RGBA", "RGBA"), "ARGB32": ("RGBA", "ARGB"), "BGRA32": ("RGBA", "BGRA"), "RGB24": ("RGB", "RGB"), "R8": ("L", "L"), "Alpha8": ("L", "L")}[fmt]
        n = w * h * len(mode[1])
        img = Image.frombytes(mode[0], (w, h), data[:n], "raw", mode[1])
    else:
        return None
    img = img.transpose(Image.FLIP_TOP_BOTTOM)
    out = io.BytesIO()
    img.convert("RGBA" if img.mode in ("RGBA", "LA", "P") else "RGB").save(out, "PNG")
    return out.getvalue()


def flip_q(q):
    return [q[0], -q[1], -q[2], q[3]]


def flip_m(m):
    # Unity row-major column-vector matrix -> conjugate by S=diag(-1,1,1,1) -> glTF column-major.
    s = [-1, 1, 1, 1]
    r = [[m[i * 4 + j] * s[i] * s[j] for j in range(4)] for i in range(4)]
    return [r[i][j] for j in range(4) for i in range(4)]


def main():
    sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
    src, dst = sys.argv[1], sys.argv[2]
    f = read(src)
    nodes = f["nodes"]
    gl = {"asset": {"version": "2.0", "generator": "ItR2-Mods navatar_to_gltf"}, "scene": 0,
          "scenes": [{"nodes": [0]}], "nodes": [], "meshes": [], "skins": [], "materials": [],
          "accessors": [], "bufferViews": [], "buffers": []}
    blob = bytearray()

    def add(data: bytes, target=None):
        while len(blob) % 4:
            blob.append(0)
        off = len(blob); blob.extend(data)
        bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target:
            bv["target"] = target
        gl["bufferViews"].append(bv)
        return len(gl["bufferViews"]) - 1

    def acc(data: bytes, ctype, count, typ, target=None, mn=None, mx=None):
        a = {"bufferView": add(data, target), "componentType": ctype, "count": count, "type": typ}
        if mn is not None:
            a["min"], a["max"] = mn, mx
        gl["accessors"].append(a)
        return len(gl["accessors"]) - 1

    # One bind pose for every renderer: the file's node pose. Unity bind poses
    # can differ per renderer (the Rex body's did), and an importer can only
    # keep one per bone. With --retarget the binds are then re-expressed
    # against the game skeleton, and humanoid bones take the game's names.
    import rig
    wu = rig.unity_worlds(nodes)
    rename = {}
    if "--retarget" in sys.argv:
        body = rig.read_body_skeleton(sys.argv[sys.argv.index("--retarget") + 1])
        we, rename = rig.retarget(nodes, f["humanoid"], wu, body)
        taken = set(body)
        for i, n in enumerate(nodes):
            if i not in rename and n["name"] in taken:
                rename[i] = n["name"] + "_av"  # never let an unmapped bone catch a game bone's pose
    else:
        we = [rig.conj(rig.U2E, m) for m in wu]
    wg = [rig.conj(rig.E2G, m) for m in we]
    # Avatars hide optional parts by scaling a bone to zero, which makes its
    # world matrix singular. Clamp the scale so locals and inverse binds exist;
    # the part still collapses to a point, as it does in the source.
    for i, m in enumerate(wg):
        t, q, sc = rig.decompose(m)
        if min(abs(x) for x in sc) < 1e-4:
            wg[i] = rig.trs(t, q, [x if abs(x) >= 1e-4 else 1e-4 for x in sc])
            print(f"node {i} {nodes[i]['name']}: zero scale {sc} clamped")
    # The importer builds the skeleton from the joints' local transforms and
    # drops non-joint ancestors (the Armature's -90 degree X rotation turned
    # the whole skeleton on its back), so make the skeleton root's ancestors
    # identity: then the root's local transform is its world transform.
    a = f["humanoid"].get("Hips", 0)
    a = nodes[a]["parent"] if a is not None and a >= 0 else -1
    while a >= 0:
        wg[a] = rig.ident()
        a = nodes[a]["parent"]
    children = {}
    for i, n in enumerate(nodes):
        local = wg[i] if n["parent"] < 0 else rig.mul(rig.inv(wg[n["parent"]]), wg[i])
        t, q, sc = rig.decompose(local)
        gn = {"name": rename.get(i, n["name"]), "translation": t, "rotation": q, "scale": sc}
        gl["nodes"].append(gn)
        if n["parent"] >= 0:
            children.setdefault(n["parent"], []).append(i)
    for p, cs in children.items():
        gl["nodes"][p]["children"] = cs

    tex_index = {}
    with_textures = "--no-textures" not in sys.argv
    for m in f["materials"]:
        n_ = m["n"]
        bc = n_["baseColor"]
        pbr = {"baseColorFactor": [1.0, 1.0, 1.0, 1.0] if n_["base"] >= 0 else [bc[0], bc[1], bc[2], 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.8}
        if with_textures and n_["base"] >= 0:
            ti = n_["base"]
            if ti not in tex_index:
                png = None
                try:
                    png = texture_png(f["textures"][ti])
                except Exception as e:  # a texture we cannot decode just stays untextured
                    print(f"texture {ti} {f['textures'][ti]['name']}: {e}")
                if png:
                    gl.setdefault("images", []).append({"bufferView": add(png), "mimeType": "image/png", "name": f["textures"][ti]["name"]})
                    gl.setdefault("textures", []).append({"source": len(gl["images"]) - 1})
                    tex_index[ti] = len(gl["textures"]) - 1
                    print(f"texture {ti} {f['textures'][ti]['name']} {f['textures'][ti]['fmt']} -> png {len(png)} bytes")
            if ti in tex_index:
                pbr["baseColorTexture"] = {"index": tex_index[ti]}
        mat = {"name": m["name"], "pbrMetallicRoughness": pbr, "doubleSided": n_["cull"] == 0}
        if n_["alpha"] == 1:
            mat["alphaMode"] = "MASK"; mat["alphaCutoff"] = n_["cutoff"]
        elif n_["alpha"] == 2:
            mat["alphaMode"] = "BLEND"
        gl["materials"].append(mat)
    if not gl["materials"]:
        gl["materials"].append({"name": "Default"})

    # Several skinned renderers become several glTF skins, and the importer then
    # makes one skeletal mesh (and skeleton) per skin. All binds are already the
    # node pose, so one skin over every node serves them all: one mesh, one skeleton.
    merged_skin = None
    if sum(1 for r in f["renderers"] if r["skinned"]) > 1:
        ibm = array("f")
        for i in range(len(nodes)):
            im = rig.inv(wg[i])
            ibm.extend([im[a][b] for b in range(4) for a in range(4)])
        gl["skins"].append({"name": "merged_skin", "joints": list(range(len(nodes))),
                            "inverseBindMatrices": acc(ibm.tobytes(), 5126, len(nodes), "MAT4")})
        merged_skin = 0
        print(f"merging {sum(1 for r in f['renderers'] if r['skinned'])} skinned renderers into one skin of {len(nodes)} joints")

    # Gear fit (--fit <file>): avatars are broader in the chest and belly than
    # the game body, and the vest and pouches sit on the game body's shell, so
    # the avatar's torso would cover them. Each line
    #   shrink <bone> <side> <up> <forward>
    # scales the skin a bone carries about that bone's joint, weighted by the
    # vertex's weight on it (in the body's own axes). Bone names are the
    # avatar's (or the game's, for mapped humanoid bones).
    fit, fit_region = {}, {}
    if "--fit" in sys.argv:
        for line in open(sys.argv[sys.argv.index("--fit") + 1], encoding="utf-8"):
            p_ = line.split("#")[0].split()
            if len(p_) == 5 and p_[0] == "shrink":
                fit[p_[1]] = [float(x) for x in p_[2:5]]
            elif len(p_) == 4 and p_[0] in ("torso", "hips"):
                fit_region[p_[0]] = [float(x) for x in p_[1:4]]
    fit_joint = {}
    # Region lines, which need no bone names (avatars carry chest skin on
    # corrective, outfit and fluff bones of their own):
    #   torso <side> <up> <forward>   every bone whose nearest humanoid ancestor
    #       (itself included) is Spine, Chest or UpperChest, about that joint;
    #   hips  <side> <up> <forward>   the same for Hips (belly, belt line).
    # Shoulders, arms, neck and legs have their own humanoid bones, so they are left out.
    if fit_region:
        hum_of = {j: h for h, j in f["humanoid"].items() if j is not None and j >= 0}
        region = {"Spine": "torso", "Chest": "torso", "UpperChest": "torso", "Hips": "hips"}
        for i in range(len(nodes)):
            a = i
            while a >= 0 and a not in hum_of:
                a = nodes[a]["parent"]
            if a >= 0 and region.get(hum_of[a]) in fit_region:
                fit_joint[i] = ((wu[a][0][3], wu[a][1][3], wu[a][2][3]), tuple(fit_region[region[hum_of[a]]]))
        print(f"fit: regions {fit_region} cover {len(fit_joint)} bones")
    if fit:
        hum = f["humanoid"]
        # Body axes in Unity world: up is +Y; forward from the feet to the toes.
        fz = 1.0
        if hum.get("LeftFoot") is not None and hum.get("LeftToes") is not None:
            fz = 1.0 if wu[hum["LeftToes"]][2][3] > wu[hum["LeftFoot"]][2][3] else -1.0
        for i, n in enumerate(nodes):
            for nm in (n["name"], rename.get(i)):
                if nm in fit:
                    sx, sy, sz = fit[nm]
                    fit_joint[i] = ((wu[i][0][3], wu[i][1][3], wu[i][2][3]), (sx, sy, sz))
                    print(f"fit: shrink {nm} (node {i}) side {sx} up {sy} forward {sz}, forward is {'+' if fz > 0 else '-'}Z")
        missing = set(fit) - {nodes[i]["name"] for i in fit_joint} - {rename.get(i) for i in fit_joint}
        if missing:
            print(f"fit: no such bones: {sorted(missing)}")

    for ri, r in enumerate(f["renderers"]):
        m = f["meshes"][r["mesh"]]
        vc = m["vc"]
        P = array("f", m["pos"])
        N = array("f", m["nrm"]) if m["nrm"] else None
        skinned = r["skinned"] and m["bi"] is not None and m["bind"] is not None
        if skinned:
            # Bake to the node pose: v_world = sum_k w_k * (W[joint_k] * bind_k) * v
            nb = len(m["bind"]) // 16
            fallback = r["root"] if r["root"] >= 0 else 0
            joints = [b if (b is not None and b >= 0) else fallback for b in (r["bones"] + [fallback] * nb)[:nb]]
            Mk = []
            for b in range(nb):
                bm = m["bind"][b * 16:(b + 1) * 16]
                Mk.append(rig.mul(wu[joints[b]], [bm[0:4], bm[4:8], bm[8:12], bm[12:16]]))
            for v in range(vc):
                x, y, z = P[v * 3], P[v * 3 + 1], P[v * 3 + 2]
                nx, ny, nz = (N[v * 3], N[v * 3 + 1], N[v * 3 + 2]) if N else (0, 0, 0)
                ox = oy = oz = onx = ony = onz = 0.0; tot = 0.0
                for k in range(4):
                    w = m["bw"][v * 4 + k]; bi = m["bi"][v * 4 + k]
                    if w > 0 and 0 <= bi < nb:
                        M = Mk[bi]
                        ox += w * (M[0][0] * x + M[0][1] * y + M[0][2] * z + M[0][3])
                        oy += w * (M[1][0] * x + M[1][1] * y + M[1][2] * z + M[1][3])
                        oz += w * (M[2][0] * x + M[2][1] * y + M[2][2] * z + M[2][3])
                        onx += w * (M[0][0] * nx + M[0][1] * ny + M[0][2] * nz)
                        ony += w * (M[1][0] * nx + M[1][1] * ny + M[1][2] * nz)
                        onz += w * (M[2][0] * nx + M[2][1] * ny + M[2][2] * nz)
                        tot += w
                if tot > 0:
                    P[v * 3], P[v * 3 + 1], P[v * 3 + 2] = ox / tot, oy / tot, oz / tot
                    if fit_joint:
                        px, py, pz = P[v * 3], P[v * 3 + 1], P[v * 3 + 2]
                        dx = dy = dz = 0.0
                        for k in range(4):
                            w = m["bw"][v * 4 + k]; bi = m["bi"][v * 4 + k]
                            if w > 0 and 0 <= bi < nb and joints[bi] in fit_joint:
                                (jx, jy, jz), (sx, sy, sz) = fit_joint[joints[bi]]
                                w /= tot
                                dx += w * (sx - 1) * (px - jx); dy += w * (sy - 1) * (py - jy); dz += w * (sz - 1) * (pz - jz)
                        P[v * 3], P[v * 3 + 1], P[v * 3 + 2] = px + dx, py + dy, pz + dz
                    if N:
                        ln = (onx * onx + ony * ony + onz * onz) ** 0.5 or 1.0
                        N[v * 3], N[v * 3 + 1], N[v * 3 + 2] = onx / ln, ony / ln, onz / ln
        for v in range(vc):
            P[v * 3] = -P[v * 3]
        mn = [min(P[k::3]) for k in range(3)]; mx = [max(P[k::3]) for k in range(3)]
        attrs = {"POSITION": acc(P.tobytes(), 5126, vc, "VEC3", 34962, mn, mx)}
        if N:
            for v in range(vc):
                N[v * 3] = -N[v * 3]
            attrs["NORMAL"] = acc(N.tobytes(), 5126, vc, "VEC3", 34962)
        if m["uv"][0]:
            dim, data = m["uv"][0]
            U = array("f", [0.0] * (vc * 2))
            for v in range(vc):
                U[v * 2] = data[v * dim]; U[v * 2 + 1] = 1.0 - data[v * dim + 1]
            attrs["TEXCOORD_0"] = acc(U.tobytes(), 5126, vc, "VEC2", 34962)
        skin = None
        if skinned:
            ibm = array("f")
            for b in range(nb):
                im = rig.inv(wg[joints[b]])
                ibm.extend([im[i][j] for j in range(4) for i in range(4)])  # column-major
            if merged_skin is None:
                gl["skins"].append({"name": r["name"] + "_skin", "joints": joints, "inverseBindMatrices": acc(ibm.tobytes(), 5126, nb, "MAT4")})
                skin = len(gl["skins"]) - 1
            else:
                skin = merged_skin
            J = array("H", [0] * (vc * 4)); W = array("f", [0.0] * (vc * 4))
            for v in range(vc):
                tot = 0.0
                for k in range(4):
                    w = m["bw"][v * 4 + k]; bi = m["bi"][v * 4 + k]
                    if w > 0 and 0 <= bi < nb:
                        J[v * 4 + k] = bi if merged_skin is None else joints[bi]; W[v * 4 + k] = w; tot += w
                if tot > 0:
                    for k in range(4):
                        W[v * 4 + k] /= tot
                else:
                    W[v * 4] = 1.0
            attrs["JOINTS_0"] = acc(J.tobytes(), 5123, vc, "VEC4", 34962)
            attrs["WEIGHTS_0"] = acc(W.tobytes(), 5126, vc, "VEC4", 34962)
        prims = []
        for si, (topo, ind) in enumerate(m["subs"]):
            if topo != 0 or len(ind) < 3:
                continue
            I = array("I", ind)
            for k in range(0, len(I) - 2, 3):
                I[k + 1], I[k + 2] = I[k + 2], I[k + 1]
            mat = r["mats"][si] if si < len(r["mats"]) and r["mats"][si] >= 0 else 0
            prims.append({"attributes": attrs, "indices": acc(I.tobytes(), 5125, len(I), "SCALAR", 34963), "material": mat})
        if not prims:
            continue
        gl["meshes"].append({"name": r["name"], "primitives": prims})
        mesh_node = {"name": r["name"] + "_mesh", "mesh": len(gl["meshes"]) - 1}
        if skin is not None:
            mesh_node["skin"] = skin
            # glTF ignores a skinned mesh node's transform; parent it to the root.
            gl["nodes"].append(mesh_node)
            gl["nodes"][0].setdefault("children", []).append(len(gl["nodes"]) - 1)
        else:
            gl["nodes"].append(mesh_node)
            gl["nodes"][r["node"]].setdefault("children", []).append(len(gl["nodes"]) - 1)
        print(f"renderer {ri} {r['name']}: {vc} verts, {len(prims)} primitives, skinned={skin is not None}")

    gl["buffers"].append({"byteLength": len(blob)})
    js = json.dumps(gl).encode("utf-8")
    while len(js) % 4:
        js += b" "
    while len(blob) % 4:
        blob.append(0)
    out = bytearray(b"glTF" + struct.pack("<II", 2, 12 + 8 + len(js) + 8 + len(blob)))
    out += struct.pack("<I", len(js)) + b"JSON" + js
    out += struct.pack("<I", len(blob)) + b"BIN\0" + blob
    open(dst, "wb").write(out)
    print(f"wrote {dst}: {len(out)} bytes, {len(gl['nodes'])} nodes, {len(gl['skins'])} skins, {len(gl['materials'])} materials")


if __name__ == "__main__":
    main()
