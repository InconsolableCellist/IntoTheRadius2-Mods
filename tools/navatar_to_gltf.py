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
       [--short-names]       texture names cut to "T<n>_<last 24 characters>", so the cooked paths
                             stay under Windows' 260-character limit (the avatar kit uses it)
       [--morphs [<regex>]]  also export matching blendshapes as morph targets (default: the
                             face: Unified Expressions, visemes and blinks), for face tracking
"""
import json
import re
import struct
import sys
from array import array

# Blendshapes face tracking and lip sync drive: Unified Expressions (VRCFaceTracking) and
# ARKit-style names, VRChat visemes (vrc.v_*, or AA_V_* on some bases) and blinks.
FACE_MORPHS = r"^(Eye|Brow|Jaw|Mouth|Lip|Tongue|Cheek|Nose|vrc\.v_|vrc\.blink|AA_V_|Blink)"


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
                rd["bones"] = list(c.arr("i") or []); rd["root"] = c.i32(); rd["mats"] = list(c.arr("i") or [])
                rd["blend"] = list(c.arr("f") or []); c.fixed("f", 6)  # the renderer's saved blendshape weights (0..100)
                f["renderers"].append(rd)
        elif tag == "END ":
            break
    # The avatar's top object carries the scale it was given in its Unity scene: VRChat users size
    # their avatar there (PhenomBlaze-Rex, a Rex 1.2 like the others, came at 1.3, so it was
    # built 1.3 times the size of the other Rexes and stood 30 cm above the game body). The game
    # body decides the size here, so drop a uniform scale on the top object; scales below it,
    # which shape the rig itself, stay.
    for n in f["nodes"]:
        sc = n["scale"]
        if n["parent"] == -1 and max(sc) - min(sc) < 1e-4 and abs(sc[0] - 1) > 1e-4 and sc[0] > 0:
            print(f"top object {n['name']}: scene scale {sc[0]:g} dropped")
            n["scale"] = [1.0, 1.0, 1.0]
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

    def sparse_acc(count, idx, val):
        """A VEC3 float accessor that is zero except at idx (ascending): a morph target's deltas."""
        mn = [min(0.0, min(val[k::3])) for k in range(3)]; mx = [max(0.0, max(val[k::3])) for k in range(3)]
        a = {"componentType": 5126, "count": count, "type": "VEC3", "min": mn, "max": mx,
             "sparse": {"count": len(idx), "indices": {"bufferView": add(idx.tobytes()), "componentType": 5125},
                        "values": {"bufferView": add(val.tobytes())}}}
        gl["accessors"].append(a)
        return len(gl["accessors"]) - 1

    morph_re = None
    if "--morphs" in sys.argv:
        k = sys.argv.index("--morphs") + 1
        morph_re = re.compile(sys.argv[k] if k < len(sys.argv) and not sys.argv[k].startswith("--") else FACE_MORPHS, re.I)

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
    # Fit options that change the skeleton (from --fit): pawscale and forearm twist bones.
    early = {}
    if "--fit" in sys.argv:
        for line in open(sys.argv[sys.argv.index("--fit") + 1], encoding="utf-8"):
            p_ = line.split("#")[0].split()
            if len(p_) == 2 and p_[0] in ("pawscale", "twistbones"):
                early[p_[0]] = float(p_[1])
    hum = f["humanoid"]

    def subtree(h):
        sub = {h}
        for i in range(len(nodes)):
            a = i
            while a >= 0 and a not in sub:
                a = nodes[a]["parent"]
            if a in sub:
                sub.add(i)
        return sub
    ps = early.get("pawscale", 1.0)
    if ps != 1.0:
        # Finger joints move towards the wrist with the skin (scaled in the skin bake below).
        for side in ("Left", "Right"):
            h = hum.get(side + "Hand")
            if h is None or h < 0:
                continue
            wx, wy, wz = wg[h][0][3], wg[h][1][3], wg[h][2][3]
            for i in subtree(h) - {h}:
                m = [row[:] for row in wg[i]]
                m[0][3] = wx + ps * (m[0][3] - wx); m[1][3] = wy + ps * (m[1][3] - wy); m[2][3] = wz + ps * (m[2][3] - wz)
                wg[i] = m
    # Forearm twist bones (twistbones 1): the game rolls the forearm skin with
    # lowerarm_twist_02 (a third of the way to the wrist) and lowerarm_twist_01 (two
    # thirds); its lowerarm_l never rolls and hand_l carries the whole pronation.
    # Avatars from VRChat have no such bones, so all of the roll met at the wrist
    # and the skin there collapsed into a thin twisted cylinder. Two bones at the
    # game's places, oriented like the forearm, take the forearm skin by distance
    # along the bone, and the retargeter drives them from the game's own.
    twist = {}  # node -> (lowerarm node, fraction)
    if early.get("twistbones", 0) >= 1:
        for side, sfx in (("Left", "l"), ("Right", "r")):
            la, h = hum.get(side + "LowerArm"), hum.get(side + "Hand")
            if la is None or h is None or la < 0 or h < 0:
                continue
            for name, frac in ((f"lowerarm_twist_02_{sfx}", 0.34), (f"lowerarm_twist_01_{sfx}", 0.66)):
                i = len(nodes)
                nodes.append(dict(name=name, parent=la, pos=[0, 0, 0], rot=[0, 0, 0, 1], scale=[1, 1, 1], active=True))
                for W_ in (wu, wg):
                    m = [row[:] for row in W_[la]]
                    for k in range(3):
                        m[k][3] = W_[la][k][3] + frac * (W_[h][k][3] - W_[la][k][3])
                    W_.append(m)
                twist[i] = (la, h, frac)
                print(f"twist bone {name} (node {i}) at {frac:.2f} of the {side.lower()} forearm")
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
                    iname = f["textures"][ti]["name"]
                    if "--short-names" in sys.argv:
                        iname = f"T{ti}_" + re.sub(r"[^A-Za-z0-9_]+", "_", iname)[-24:].strip("_")
                    gl.setdefault("images", []).append({"bufferView": add(png), "mimeType": "image/png", "name": iname})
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
    paw_scale = 1.0
    if "--fit" in sys.argv:
        for line in open(sys.argv[sys.argv.index("--fit") + 1], encoding="utf-8"):
            p_ = line.split("#")[0].split()
            if len(p_) == 5 and p_[0] == "shrink":
                fit[p_[1]] = [float(x) for x in p_[2:5]]
            elif len(p_) == 4 and p_[0] in ("torso", "hips"):
                fit_region[p_[0]] = [float(x) for x in p_[1:4]]
            elif len(p_) == 2 and p_[0] == "pawscale":
                paw_scale = float(p_[1])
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
    # Paw scale (pawscale <factor>): the hands and fingers, skin and joints, scaled
    # about the wrist. Avatar paws are about 1.3x a gloved human hand (26 cm wrist
    # to claw tip against about 19 cm), so held guns looked toy-sized.
    paw_nodes = {}
    if paw_scale != 1.0:
        hum = f["humanoid"]
        for side in ("Left", "Right"):
            h = hum.get(side + "Hand")
            if h is None or h < 0:
                continue
            sub = {h}
            for i, n in enumerate(nodes):
                a = i
                while a >= 0 and a not in sub:
                    a = nodes[a]["parent"]
                if a in sub:
                    sub.add(i)
            wrist = (wu[h][0][3], wu[h][1][3], wu[h][2][3])
            for i in sub:
                fit_joint[i] = (wrist, (paw_scale, paw_scale, paw_scale))
            paw_nodes[h] = sub
            print(f"fit: pawscale {paw_scale} on {side.lower()} hand, {len(sub)} bones")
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

    # Forearm skin onto the twist bones: a vertex's lowerarm weight is shared out
    # between lowerarm (fraction 0), twist_02 (0.34) and twist_01 (0.66) by where
    # the vertex lies along the forearm (linear between neighbours; past 0.66 all
    # twist_01). Hand weights are left alone. At most 4 influences: when no slot
    # is free the smallest weight gives way.
    by_arm = {}
    for i, (la, h, frac) in twist.items():
        by_arm.setdefault(la, {"h": h, "bones": []})["bones"].append((frac, i))
    for la, a in by_arm.items():
        a["bones"].sort()
        a["anchors"] = [(0.0, la)] + a["bones"]
        p0 = [-wg[la][0][3], wg[la][1][3], wg[la][2][3]]  # wg is glTF space; P is compared before its X flip
        p1 = [-wg[a["h"]][0][3], wg[a["h"]][1][3], wg[a["h"]][2][3]]
        d = [p1[k] - p0[k] for k in range(3)]
        a["p0"], a["d"], a["dd"] = p0, d, sum(x * x for x in d) or 1.0

    def split_twist(v, J, W, P, joints_list):
        def node_of(slot):
            return J[v * 4 + slot] if joints_list is None else joints_list[J[v * 4 + slot]]

        def index_for(node):
            if joints_list is None:
                return node
            if node not in joints_list:
                joints_list.append(node)
            return joints_list.index(node)
        for slot in range(4):
            w = W[v * 4 + slot]
            if w <= 0:
                continue
            la = node_of(slot)
            if la not in by_arm:
                continue
            a = by_arm[la]
            x = [-P[v * 3], P[v * 3 + 1], P[v * 3 + 2]]  # P is already X-flipped here
            t = sum((x[k] - a["p0"][k]) * a["d"][k] for k in range(3)) / a["dd"]
            anc = a["anchors"]
            if t <= anc[0][0]:
                continue
            share = {}
            if t >= anc[-1][0]:
                share[anc[-1][1]] = 1.0
            else:
                for (f0, n0), (f1, n1) in zip(anc, anc[1:]):
                    if f0 <= t <= f1:
                        u = (t - f0) / (f1 - f0)
                        share[n0] = 1.0 - u; share[n1] = u
                        break
            # the lowerarm slot keeps its own share, the rest goes to twist bones
            W[v * 4 + slot] = w * share.pop(la, 0.0)
            for node, sh in share.items():
                add = w * sh
                if add <= 0:
                    continue
                free = [k for k in range(4) if W[v * 4 + k] <= 0]
                k = free[0] if free else min(range(4), key=lambda k: W[v * 4 + k])
                J[v * 4 + k] = index_for(node); W[v * 4 + k] = add
            tot = sum(W[v * 4:v * 4 + 4]) or 1.0
            for k in range(4):
                W[v * 4 + k] /= tot
            break

    for ri, r in enumerate(f["renderers"]):
        m = f["meshes"][r["mesh"]]
        vc = m["vc"]
        P = array("f", m["pos"])
        N = array("f", m["nrm"]) if m["nrm"] else None
        # The avatar as its author saved it: every blendshape the renderer has at a
        # non-zero weight is baked into the mesh (an outfit's hidden ears, a slimmer
        # waist). Unity interpolates between a shape's frames by weight.
        for si, w in enumerate(r.get("blend", [])):
            if w == 0 or si >= len(m["shapes"]):
                continue
            name, frames = m["shapes"][si]
            if not frames:
                continue
            frames = sorted(frames, key=lambda fr: fr[0])
            lo, hi, a_ = None, frames[0], w / frames[0][0] if frames[0][0] else 0.0
            for k in range(len(frames) - 1):
                if frames[k][0] <= w <= frames[k + 1][0]:
                    lo, hi = frames[k], frames[k + 1]
                    a_ = (w - lo[0]) / ((hi[0] - lo[0]) or 1.0)
                    break
            else:
                if w > frames[-1][0]:
                    hi, a_ = frames[-1], w / frames[-1][0]
            for fr, k_ in ((hi, a_), (lo, 1.0 - a_)):
                if fr is None or k_ == 0:
                    continue
                _, ind, dp, dn, _dt = fr
                cnt = len(dp) // 3 if dp is not None else 0
                for j in range(cnt):
                    v = ind[j] if ind is not None and len(ind) else j
                    if 0 <= v < vc:
                        P[v * 3] += k_ * dp[j * 3]; P[v * 3 + 1] += k_ * dp[j * 3 + 1]; P[v * 3 + 2] += k_ * dp[j * 3 + 2]
                        if N and dn is not None and len(dn) >= (j + 1) * 3:
                            N[v * 3] += k_ * dn[j * 3]; N[v * 3 + 1] += k_ * dn[j * 3 + 1]; N[v * 3 + 2] += k_ * dn[j * 3 + 2]
            print(f"renderer {ri} {r['name']}: blendshape {name} baked at {w:g}")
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
        # Morph targets (--morphs): each chosen shape at full weight, its deltas taken through the
        # same skin matrices and fit scaling as the positions (both are linear in the offset), then
        # mirrored like them. A shape the author saved at a non-zero weight is baked above and
        # left out here, or it would apply twice.
        targets = []
        if morph_re is not None:
            saved = r.get("blend", [])
            for si, (name, frames) in enumerate(m["shapes"]):
                if not frames or not morph_re.match(name) or (si < len(saved) and saved[si] != 0):
                    continue
                wmax, ind, dp, _dn, _dt = max(frames, key=lambda fr: fr[0])
                if dp is None or not len(dp) or not wmax:
                    continue
                k_ = 100.0 / wmax  # Unity weights run 0..100; a target is the shape at 100
                out = {}
                for j in range(len(dp) // 3):
                    v = ind[j] if ind is not None and len(ind) else j
                    dx, dy, dz = dp[j * 3] * k_, dp[j * 3 + 1] * k_, dp[j * 3 + 2] * k_
                    if not (0 <= v < vc) or (dx == 0 and dy == 0 and dz == 0):
                        continue
                    if skinned:
                        ox = oy = oz = 0.0; tot = 0.0
                        for kk in range(4):
                            w = m["bw"][v * 4 + kk]; bi = m["bi"][v * 4 + kk]
                            if w > 0 and 0 <= bi < nb:
                                M = Mk[bi]
                                ox += w * (M[0][0] * dx + M[0][1] * dy + M[0][2] * dz)
                                oy += w * (M[1][0] * dx + M[1][1] * dy + M[1][2] * dz)
                                oz += w * (M[2][0] * dx + M[2][1] * dy + M[2][2] * dz)
                                tot += w
                        if tot > 0:
                            dx, dy, dz = ox / tot, oy / tot, oz / tot
                            if fit_joint:
                                fx = fy = fz = 0.0
                                for kk in range(4):
                                    w = m["bw"][v * 4 + kk]; bi = m["bi"][v * 4 + kk]
                                    if w > 0 and 0 <= bi < nb and joints[bi] in fit_joint:
                                        _, (sx, sy, sz) = fit_joint[joints[bi]]
                                        fx += w / tot * (sx - 1); fy += w / tot * (sy - 1); fz += w / tot * (sz - 1)
                                dx, dy, dz = dx * (1 + fx), dy * (1 + fy), dz * (1 + fz)
                    out[v] = (-dx, dy, dz)
                if out:
                    idx = array("I", sorted(out)); val = array("f")
                    for v in idx:
                        val.extend(out[v])
                    targets.append((name, sparse_acc(vc, idx, val)))
            if targets:
                print(f"renderer {ri} {r['name']}: {len(targets)} morph targets")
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
                if twist:
                    split_twist(v, J, W, P, joints if merged_skin is None else None)
            # Inverse binds after the weights: the twist split may have added joints.
            if merged_skin is None:
                ibm = array("f")
                for b in range(len(joints)):
                    im = rig.inv(wg[joints[b]])
                    ibm.extend([im[i][j] for j in range(4) for i in range(4)])  # column-major
                gl["skins"].append({"name": r["name"] + "_skin", "joints": joints, "inverseBindMatrices": acc(ibm.tobytes(), 5126, len(joints), "MAT4")})
                skin = len(gl["skins"]) - 1
            else:
                skin = merged_skin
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
            prim = {"attributes": attrs, "indices": acc(I.tobytes(), 5125, len(I), "SCALAR", 34963), "material": mat}
            if targets:
                prim["targets"] = [{"POSITION": a} for _, a in targets]
            prims.append(prim)
        if not prims:
            continue
        gmesh = {"name": r["name"], "primitives": prims}
        if targets:
            gmesh["weights"] = [0.0] * len(targets)
            gmesh["extras"] = {"targetNames": [n for n, _ in targets]}
        gl["meshes"].append(gmesh)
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
