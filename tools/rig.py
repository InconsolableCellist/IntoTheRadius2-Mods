"""Bind-pose baking and retargeting for navatar_to_gltf.py (pure Python, no numpy).

Spaces:
  Unity  left-handed, Y up, +Z forward, metres (navatar files)
  glTF   right-handed, Y up, +Z forward, metres (Unity X negated)
  UE     left-handed, Z up, metres*100; the glTF importer maps glTF (x, y, z) to
         UE (100x, 100z, 100y). Checked against the imported Rex skeleton.

Matrices are 4x4 row-major lists for column vectors (p' = M p).

Retarget (leader pose). UE's SetLeaderPoseComponent gives each follower bone the
leader bone's *component-space* transform, matched by name, and skins with the
follower's own inverse reference pose. Bones the leader lacks keep their
reference local transform under their (driven) parent. So for an avatar bone b
driven by game bone B:

    skin_b = L_B(runtime) * inverse(F_b)

where F_b is the avatar bind we write. Choosing

    F_b = rotation (Q_b^-1 * R_B), translation p_b

(R_B the game bone's reference rotation, p_b the avatar joint, Q_b the world
rotation that swings the avatar bone's rest direction onto the game bone's rest
direction) makes skin_b at the game reference pose equal
T(p_B) * Q_b * T(-p_b): the avatar segment swung into the game's rest pose with
its joint on the game joint. From there it follows every pose the game body
takes. Unmapped avatar bones (tail, ears, toes) keep their offset from the
nearest mapped ancestor, so they ride along with it.
"""
import math

# Unity humanoid bone -> game body bone (UE5 mannequin naming, as dumped from
# the player's CharacterMesh0). Chosen by height and role; see STAGE1.md.
HUMANOID_TO_BODY = {
    "Hips": "pelvis", "Spine": "spine_03", "Chest": "spine_04", "UpperChest": "spine_05",
    "Neck": "neck_01", "Head": "Head",
    "LeftShoulder": "clavicle_l", "LeftUpperArm": "upperarm_l", "LeftLowerArm": "lowerarm_l", "LeftHand": "hand_l",
    "RightShoulder": "clavicle_r", "RightUpperArm": "upperarm_r", "RightLowerArm": "lowerarm_r", "RightHand": "hand_r",
    "LeftUpperLeg": "thigh_l", "LeftLowerLeg": "calf_l", "LeftFoot": "foot_l", "LeftToes": "ball_l",
    "RightUpperLeg": "thigh_r", "RightLowerLeg": "calf_r", "RightFoot": "foot_r", "RightToes": "ball_r",
}
for side, s in (("Left", "l"), ("Right", "r")):
    for f_h, f_b in (("Thumb", "thumb"), ("Index", "index"), ("Middle", "middle"), ("Ring", "ring"), ("Little", "pinky")):
        for k, part in enumerate(("Proximal", "Intermediate", "Distal"), 1):
            HUMANOID_TO_BODY[f"{side}{f_h}{part}"] = f"{f_b}_0{k}_{s}"

# Direction used to align each mapped bone: humanoid child to aim at. Bones not
# listed inherit their parent's swing (ends of chains) or none (torso root).
AIM = {
    "Spine": "Chest", "Chest": "Neck", "UpperChest": "Neck", "Neck": "Head",
    "LeftShoulder": "LeftUpperArm", "LeftUpperArm": "LeftLowerArm", "LeftLowerArm": "LeftHand", "LeftHand": "LeftMiddleProximal",
    "RightShoulder": "RightUpperArm", "RightUpperArm": "RightLowerArm", "RightLowerArm": "RightHand", "RightHand": "RightMiddleProximal",
    "LeftUpperLeg": "LeftLowerLeg", "LeftLowerLeg": "LeftFoot", "LeftFoot": "LeftToes",
    "RightUpperLeg": "RightLowerLeg", "RightLowerLeg": "RightFoot", "RightFoot": "RightToes",
}
for side in ("Left", "Right"):
    for f in ("Thumb", "Index", "Middle", "Ring", "Little"):
        AIM[f"{side}{f}Proximal"] = f"{side}{f}Intermediate"
        AIM[f"{side}{f}Intermediate"] = f"{side}{f}Distal"


# ---- small linear algebra --------------------------------------------------

def ident():
    return [[1.0 if i == j else 0.0 for j in range(4)] for i in range(4)]


def mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def inv(m):
    """General 4x4 inverse (Gauss-Jordan)."""
    a = [row[:] + [1.0 if i == j else 0.0 for j in range(4)] for i, row in enumerate(m)]
    for c in range(4):
        p = max(range(c, 4), key=lambda r: abs(a[r][c]))
        a[c], a[p] = a[p], a[c]
        d = a[c][c]
        a[c] = [x / d for x in a[c]]
        for r in range(4):
            if r != c and a[r][c] != 0.0:
                f = a[r][c]
                a[r] = [x - f * y for x, y in zip(a[r], a[c])]
    return [row[4:] for row in a]


def quat_to_m3(q):
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w) or 1.0
    x, y, z, w = x / n, y / n, z / n, w / n
    return [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]


def m3_to_quat(m):
    t = m[0][0] + m[1][1] + m[2][2]
    if t > 0:
        s = math.sqrt(t + 1.0) * 2
        return [(m[2][1] - m[1][2]) / s, (m[0][2] - m[2][0]) / s, (m[1][0] - m[0][1]) / s, 0.25 * s]
    if m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        s = math.sqrt(1.0 + m[0][0] - m[1][1] - m[2][2]) * 2
        return [0.25 * s, (m[0][1] + m[1][0]) / s, (m[0][2] + m[2][0]) / s, (m[2][1] - m[1][2]) / s]
    if m[1][1] > m[2][2]:
        s = math.sqrt(1.0 + m[1][1] - m[0][0] - m[2][2]) * 2
        return [(m[0][1] + m[1][0]) / s, 0.25 * s, (m[1][2] + m[2][1]) / s, (m[0][2] - m[2][0]) / s]
    s = math.sqrt(1.0 + m[2][2] - m[0][0] - m[1][1]) * 2
    return [(m[0][2] + m[2][0]) / s, (m[1][2] + m[2][1]) / s, 0.25 * s, (m[1][0] - m[0][1]) / s]


def trs(t, q, s=(1.0, 1.0, 1.0)):
    r = quat_to_m3(q)
    return [[r[0][0] * s[0], r[0][1] * s[1], r[0][2] * s[2], t[0]],
            [r[1][0] * s[0], r[1][1] * s[1], r[1][2] * s[2], t[1]],
            [r[2][0] * s[0], r[2][1] * s[1], r[2][2] * s[2], t[2]],
            [0.0, 0.0, 0.0, 1.0]]


def decompose(m):
    s = [math.sqrt(sum(m[r][c] ** 2 for r in range(3))) for c in range(3)]
    r = [[m[i][j] / (s[j] or 1.0) for j in range(3)] for i in range(3)]
    return [m[0][3], m[1][3], m[2][3]], m3_to_quat(r), s


def rot_part(m):
    return [[m[i][j] for j in range(3)] for i in range(3)]


def with_rot_pos(r3, p):
    return [[r3[0][0], r3[0][1], r3[0][2], p[0]], [r3[1][0], r3[1][1], r3[1][2], p[1]],
            [r3[2][0], r3[2][1], r3[2][2], p[2]], [0.0, 0.0, 0.0, 1.0]]


def m3mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def m3t(a):
    return [[a[j][i] for j in range(3)] for i in range(3)]


def norm(v):
    n = math.sqrt(sum(x * x for x in v)) or 1.0
    return [x / n for x in v]


def swing(a, b):
    """Rotation matrix taking direction a onto direction b (shortest arc)."""
    a, b = norm(a), norm(b)
    c = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
    d = sum(x * y for x, y in zip(a, b))
    if d < -0.999999:
        ax = norm([1, 0, 0] if abs(a[0]) < 0.9 else [0, 1, 0])
        ax = norm([a[1] * ax[2] - a[2] * ax[1], a[2] * ax[0] - a[0] * ax[2], a[0] * ax[1] - a[1] * ax[0]])
        return quat_to_m3([ax[0], ax[1], ax[2], 0.0])
    q = [c[0], c[1], c[2], 1.0 + d]
    return quat_to_m3(q)


# ---- space changes ---------------------------------------------------------

# x_ue = U2E x_unity (cm); x_ue = G2E x_gltf (cm)
U2E = [[-100.0, 0, 0, 0], [0, 0, 100.0, 0], [0, 100.0, 0, 0], [0, 0, 0, 1.0]]
G2E = [[100.0, 0, 0, 0], [0, 0, 100.0, 0], [0, 100.0, 0, 0], [0, 0, 0, 1.0]]
U2G = [[-1.0, 0, 0, 0], [0, 1.0, 0, 0], [0, 0, 1.0, 0], [0, 0, 0, 1.0]]
E2G = inv(G2E)


def conj(c, m):
    return mul(mul(c, m), inv(c))


def unity_worlds(nodes):
    w = [None] * len(nodes)

    def get(i):
        if w[i] is None:
            n = nodes[i]
            local = trs(n["pos"], n["rot"], n["scale"])
            w[i] = mul(get(n["parent"]), local) if n["parent"] >= 0 else local
        return w[i]

    for i in range(len(nodes)):
        get(i)
    return w


def read_body_skeleton(path):
    """skel-body-ref.txt from the ItR2Avatar mod: name -> (pos, quat) in UE component space."""
    out = {}
    for line in open(path, encoding="utf-8", errors="replace"):
        if line.startswith("#"):
            continue
        parts = [p.split() for p in line.split("|")]
        if len(parts) < 3 or len(parts[0]) < 2:
            continue
        out[parts[0][1]] = ([float(x) for x in parts[1][:3]], [float(x) for x in parts[2][:4]])
    return out


def retarget(nodes, humanoid, wu, body, log=print):
    """Returns (worlds_ue, rename) where worlds_ue[i] is the new bind of node i in UE space."""
    we = [conj(U2E, m) for m in wu]
    hips = humanoid.get("Hips")
    if hips is None:
        raise ValueError("avatar has no humanoid Hips")
    children = {}
    for i, n in enumerate(nodes):
        children.setdefault(n["parent"], []).append(i)
    node_to_h = {v: k for k, v in humanoid.items() if v is not None and v >= 0}
    pos = lambda m: [m[0][3], m[1][3], m[2][3]]
    out = list(we)
    rename = {}
    swing_of = {}

    def visit(i, mapped_anc):
        h = node_to_h.get(i)
        bname = HUMANOID_TO_BODY.get(h) if h else None
        if bname and bname in body:
            p_b, q_b = body[bname]
            r_body = quat_to_m3(q_b)
            aim = AIM.get(h)
            if aim and humanoid.get(aim) is not None and HUMANOID_TO_BODY.get(aim) in body:
                d_av = [a - b for a, b in zip(pos(we[humanoid[aim]]), pos(we[i]))]
                d_bd = [a - b for a, b in zip(body[HUMANOID_TO_BODY[aim]][0], p_b)]
                q = swing(d_av, d_bd)
            elif mapped_anc is not None:
                q = swing_of[mapped_anc]
            else:
                q = [[1.0, 0, 0], [0, 1.0, 0], [0, 0, 1.0]]
            swing_of[i] = q
            out[i] = with_rot_pos(m3mul(m3t(q), r_body), pos(we[i]))
            rename[i] = bname
            anc = i
        else:
            if mapped_anc is not None:
                # Turn with the mapped ancestor but keep the joint where it is.
                # (Skinning does not depend on this choice; sockets, physics
                # and the editor's reference pose do.)
                turn = m3mul(rot_part(out[mapped_anc]), m3t(rot_part(we[mapped_anc])))
                out[i] = with_rot_pos(m3mul(turn, rot_part(we[i])), pos(we[i]))
            anc = mapped_anc
        for c in children.get(i, []):
            visit(c, anc)

    visit(hips, None)
    log(f"retarget: {len(rename)} bones mapped to the game skeleton; others follow their mapped parent")
    for h in ("Hips", "Spine", "Chest", "Neck", "Head", "LeftUpperArm", "LeftHand", "LeftUpperLeg", "LeftFoot"):
        i = humanoid.get(h)
        if i is not None and i in rename:
            b = body[rename[i]][0]
            log(f"  {h:14s} -> {rename[i]:12s} avatar joint ({pos(we[i])[0]:7.1f} {pos(we[i])[1]:7.1f} {pos(we[i])[2]:7.1f})"
                f"  game joint ({b[0]:7.1f} {b[1]:7.1f} {b[2]:7.1f})")
    return out, rename
