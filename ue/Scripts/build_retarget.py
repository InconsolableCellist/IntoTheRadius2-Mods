"""Builds the runtime retarget for one avatar (UnrealEditor-Cmd -run=pythonscript).

Leader pose copies the game body's bone *positions*, which stretches an avatar
whose proportions differ (Rex's neck was pulled up to the human head height).
Instead the avatar runs its own anim blueprint: Retarget Pose From Mesh, with
the hidden game body (the component it is attached to) as the source. The
IK Retargeter copies rotations along matched chains, scales the pelvis by the
height ratio and solves hand and foot goals for the avatar's own limb lengths.

Assets, all under /Game/Mods/ItR2Avatars so the pak label cooks them:
  Shared/IKR_GameBody      source rig, authored on GameBodyProxy (same bone names
                           and reference pose as the game body, built from the
                           skeleton dump by tools/skeleton_proxy_gltf.py)
  <Name>/IKR_<Name>        target rig on the avatar mesh
  <Name>/RTG_<Name>        retargeter
  <Name>/ABP_<Name>        anim blueprint (built by the ItR2AvatarTools plugin)

usage: build_retarget.py <Name> [hands_to_source=1]
"""
import sys

import math
import os
import unreal

ROOT = "/Game/Mods/ItR2Avatars"
PROXY = ROOT + "/GameBodyProxy/GameBodyProxy.GameBodyProxy"


def log(msg):
    unreal.log("[ItR2Retarget] " + msg)


def fresh(name, path, cls, factory):
    full = f"{path}/{name}"
    if unreal.EditorAssetLibrary.does_asset_exist(full):
        unreal.EditorAssetLibrary.delete_asset(full)
    return unreal.AssetToolsHelpers.get_asset_tools().create_asset(name, path, cls, factory)


def chain_desc(c, ch):
    def g(n):
        try:
            return str(ch.get_editor_property(n))
        except Exception:  # noqa: BLE001
            return "?"
    cn = g("chain_name")
    try:
        sb, eb = c.get_retarget_chain_start_bone(cn), c.get_retarget_chain_end_bone(cn)
    except Exception:  # noqa: BLE001
        sb = eb = "?"
    return f"{cn}({sb}->{eb}, goal {g('ik_goal_name')})"


def make_rig(name, path, mesh):
    rig = fresh(name, path, unreal.IKRigDefinition, unreal.IKRigDefinitionFactory())
    c = unreal.IKRigController.get_controller(rig)
    c.set_skeletal_mesh(mesh)
    ok = c.apply_auto_generated_retarget_definition()
    log(f"{name}: auto retarget definition -> {ok}")
    try:
        ok = c.apply_auto_fbik()
        log(f"{name}: auto FBIK -> {ok}")
        # The pelvis stays where the root retarget put it. By default (pre-pull) the solver
        # dragged it toward the feet goals: with a short body height setting (the game's legs
        # scaled to 0.685) the avatar's pelvis ended 14 cm in front of the game's, chest out of
        # the vest (measured 2026-12-17). The legs are fitted to the game's in the anim blueprint.
        for i in range(c.get_num_solvers()):
            sv = c.get_solver_at_index(i)
            if isinstance(sv, unreal.IKRigFBIKSolver):
                sv.set_editor_property("root_behavior", unreal.PBIKRootBehavior.PIN_TO_INPUT)
                log(f"{name}: FBIK solver {i}: root pinned to the input pose")
    except Exception as e:  # noqa: BLE001
        log(f"{name}: auto FBIK failed: {e}")
    have = {str(ch.get_editor_property("chain_name")) for ch in c.get_retarget_chains()}
    if "Spine" not in have:
        # Humanoid avatars usually map only three spine bones (spine_03..05 after
        # renaming), which the auto characterisation does not recognise.
        for start, end in [(a, b) for a in ("spine_01", "spine_02", "spine_03") for b in ("spine_05", "spine_04")]:
            try:
                r = c.add_retarget_chain("Spine", start, end, "")
            except Exception as e:  # noqa: BLE001
                log(f"{name}: add Spine {start}: {e}")
                r = None
            log(f"{name}: add Spine {start}->{end} -> {r}")
            if r and str(r) != "None":
                log(f"{name}: added Spine chain {start}->{end}")
                break
    # Forearm twist bones (the game's own, and the avatar's made by navatar_to_gltf
    # twistbones): one chain each, mapped by name, so the avatar's forearm skin rolls
    # with the game's instead of all the pronation meeting at the wrist.
    for side in ("l", "r"):
        for k in ("01", "02"):
            bone = f"lowerarm_twist_{k}_{side}"
            cn = f"{'Left' if side == 'l' else 'Right'}ForearmTwist{k}"
            try:
                r = c.add_retarget_chain(cn, bone, bone, "")
                log(f"{name}: twist chain {cn} ({bone}) -> {r}")
            except Exception as e:  # noqa: BLE001
                log(f"{name}: no twist chain {cn}: {e}")
    if True:
        # The game's leg chains end at the toes (ball_l/r) with the foot goals
        # there; most avatars have no toe bones and end theirs at the ankle. End
        # every leg chain at the ankle (the game's and an avatar's with toes too),
        # so the avatar's ankle goes where the game's is.
        for side, chain, goal in (("l", "LeftLeg", "LeftFootIK"), ("r", "RightLeg", "RightFootIK")):
            try:
                c.set_retarget_chain_end_bone(chain, f"foot_{side}")
                c.set_goal_bone(goal, f"foot_{side}")
                log(f"{name}: {chain} ends at foot_{side}, goal {goal} on foot_{side}")
            except Exception as e:  # noqa: BLE001
                log(f"{name}: {chain} end at foot_{side} failed: {e}")
    chains = c.get_retarget_chains()
    log(f"{name}: root {c.get_retarget_root()}, {len(chains)} chains: " + ", ".join(chain_desc(c, ch) for ch in chains))
    unreal.EditorAssetLibrary.save_loaded_asset(rig, False)
    return rig


# Spring scales for the PhysBone settings (see AddDynamicChains): rad/s per unit of pull, and the lag cap.
DYN_SPRING = float(os.environ.get("ITR2_DYN_SPRING", "15"))
DYN_LAG = float(os.environ.get("ITR2_DYN_LAG", "1"))


def read_dynamics(name):
    """chain lines of avatars/<Name>.dynamics.txt (tools/dynamics.py): the avatar's PhysBone chains."""
    path = os.path.join(unreal.Paths.convert_relative_path_to_full(unreal.Paths.project_dir()), "..", "..", "avatars", f"{name}.dynamics.txt")
    out = []
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            p = line.split("#")[0].split()
            if len(p) == 12 and p[0] == "chain":
                c = unreal.ItR2DynamicChain()
                c.set_editor_property("first", p[1])
                c.set_editor_property("last", p[2])
                for k, v in (("pull", p[4]), ("spring", p[5]), ("stiffness", p[6]), ("gravity", p[7]), ("immobile", p[8]), ("max_angle", p[10])):
                    c.set_editor_property(k, float(v))
                out.append(c)
    log(f"dynamics file {os.path.normpath(path)}: {len(out)} chains")
    return out


def read_lean(name):
    """lean <bone> <degrees> lines of avatars/<Name>.fit.txt (beside the project)."""
    path = os.path.join(unreal.Paths.convert_relative_path_to_full(unreal.Paths.project_dir()), "..", "..", "avatars", f"{name}.fit.txt")
    out = []
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            p = line.split("#")[0].split()
            if len(p) == 3 and p[0] == "lean":
                out.append((p[1], float(p[2])))
    log(f"fit file {os.path.normpath(path)}: {len(out)} lean lines")
    return out


def qmul(a, b):
    """Hamilton product a*b (apply b, then a)."""
    return unreal.Quat(
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z)


def apply_root_lift(rc, name):
    """rootlift <cm> in the fit file: raise the avatar's pelvis by that much (the
    retarget root's static offset), feet staying on the game's ankles.

    The avatars' legs (thigh 43.6 + calf 52.8 cm) are 5 cm longer than the game
    body's (46.3 + 45.2), but the root is placed by the ratio of the reference pelvis
    heights, which put the avatar's pelvis 1.5 cm lower above the ankle than the
    game's. Its knees were 20 degrees more bent than the game body's in every pose
    (measured 2026-12-16: standing 94 against 114, looking down 144 against 169); a
    friend found them far too bent. From the knee triangle the pelvis needed 4 to 10
    cm more by pose."""
    path = os.path.join(unreal.Paths.convert_relative_path_to_full(unreal.Paths.project_dir()), "..", "..", "avatars", f"{name}.fit.txt")
    lift = 0.0
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            p = line.split("#")[0].split()
            if len(p) == 2 and p[0] == "rootlift":
                lift = float(p[1])
    rs = rc.get_root_settings()
    # Horizontally the pelvis is put exactly where the game body's is. Retargeted, its forward
    # position was scaled like its height: with a short body height setting the game holds its
    # pelvis further from its origin and the avatar ended 11 to 16 cm in front of it, chest
    # out of the vest (measured 2026-12-17 at body height 160; 1 cm at 186).
    rs.set_editor_property("blend_to_source", 1.0)
    rs.set_editor_property("blend_to_source_weights", unreal.Vector(1.0, 1.0, 0.0))
    if lift:
        rs.set_editor_property("translation_offset", unreal.Vector(0.0, 0.0, lift))
    rc.set_root_settings(rs)
    log(f"root lifted {lift:.1f} cm, horizontal from the game's pelvis")


def apply_lean(rc, mesh, name):
    """Gear fit: lean the avatar's upper body back in the target retarget pose.

    The retargeter copies the game body's motion as rotations relative to the
    two retarget poses, so a bone tilted back in the target's retarget pose
    stays tilted back by that much in every pose. Avatars that stoop forward
    otherwise bury the vest's shoulder straps and pouches in their chest.
    Positive degrees lean back. The axis is the body's left-right axis, found
    from the thighs; back is found from the feet and toes.
    """
    leans = read_lean(name)
    if not leans:
        return
    pose = unreal.AnimPoseExtensions.get_reference_pose(mesh.skeleton)
    W = unreal.AnimPoseSpaces.WORLD

    def at(b):
        return unreal.AnimPoseExtensions.get_bone_pose(pose, b, W)

    side = (at("thigh_r").translation - at("thigh_l").translation)
    side.z = 0.0
    side = side.normal()
    fwd = at("ball_l").translation - at("foot_l").translation
    fwd.z = 0.0
    fwd = fwd.normal()
    for bone, deg in leans:
        t = at(bone)
        tip = None
        for child in ("neck_01", "Head"):
            try:
                tip = at(child).translation - t.translation
                break
            except Exception:  # noqa: BLE001
                pass
        best = None
        for sign in (1.0, -1.0):
            a = math.radians(deg) * sign / 2
            q = unreal.Quat(side.x * math.sin(a), side.y * math.sin(a), side.z * math.sin(a), math.cos(a))
            moved = q.rotate_vector(tip) - tip
            back = -(moved.x * fwd.x + moved.y * fwd.y + moved.z * fwd.z)
            if best is None or back > best[0]:
                best = (back, q)
        q_world = best[1]
        # The offset is a local-space delta on the bone: express the world-axis
        # rotation in the bone's frame.
        r = t.rotation
        q_local = qmul(qmul(r.inversed(), q_world), r)
        old = rc.get_rotation_offset_for_retarget_pose_bone(bone, unreal.RetargetSourceOrTarget.TARGET)
        rc.set_rotation_offset_for_retarget_pose_bone(bone, qmul(old, q_local), unreal.RetargetSourceOrTarget.TARGET)
        log(f"lean {bone} back {deg} degrees (tip moves back {best[0]:.1f} cm)")


TGT = unreal.RetargetSourceOrTarget.TARGET


def posed(mesh, rc=None):
    """bone -> (position, rotation) function in component space: the reference pose, with the
    target retarget pose's rotation offsets applied when rc is given."""
    pose = unreal.AnimPoseExtensions.get_reference_pose(mesh.skeleton)
    LOCAL = unreal.AnimPoseSpaces.LOCAL
    cache = {}

    def at(b):
        b = str(b)
        if b in cache:
            return cache[b]
        t = unreal.AnimPoseExtensions.get_bone_pose(pose, b, LOCAL)
        parent = parent_of(b, t)
        q = t.rotation
        if rc:
            q = qmul(q, rc.get_rotation_offset_for_retarget_pose_bone(b, TGT))
        if parent in ("None", ""):
            r = (t.translation, q)
        else:
            pp, pq = at(parent)
            r = (pp + pq.rotate_vector(t.translation), qmul(pq, q))
        cache[b] = r
        return r

    # Python has no "parent of a bone": take the first bone whose reference transform,
    # with this bone's local transform on top, lands on this bone's.
    world = {str(b): unreal.AnimPoseExtensions.get_bone_pose(pose, b, unreal.AnimPoseSpaces.WORLD)
             for b in unreal.AnimPoseExtensions.get_bone_names(pose)}

    def parent_of(b, t):
        w = world[b]
        for n, p in world.items():
            if n == b:
                return "None"  # parents come first; none before it, so it is the root
            if (p.translation + p.rotation.rotate_vector(t.translation) - w.translation).length() < 0.01:
                q = qmul(p.rotation, t.rotation)
                if abs(q.x * w.rotation.x + q.y * w.rotation.y + q.z * w.rotation.z + q.w * w.rotation.w) > 0.99999:
                    return n
        return "None"

    return at


def direction(at, a, b):
    d = at(b)[0] - at(a)[0]
    return d.normal()


def between(a, b):
    """Shortest rotation taking unit vector a to unit vector b."""
    c = a.cross(b)
    w = 1.0 + a.dot(b)
    q = unreal.Quat(c.x, c.y, c.z, w)
    n = math.sqrt(q.x ** 2 + q.y ** 2 + q.z ** 2 + q.w ** 2)
    return unreal.Quat(q.x / n, q.y / n, q.z / n, q.w / n)


def deg(a, b):
    return math.degrees(math.acos(max(-1.0, min(1.0, a.dot(b)))))


def align_fingers(rc, src_mesh, dst_mesh):
    """Give the target's retarget pose the source's finger directions, segment by segment.

    Auto align leaves the fingers as they are: the game's rest fingers are curled, an
    avatar's T-pose fingers are straight, and that difference was then missing from every
    grip (2026-12-13: second joints 37 degrees on Rex against the game's 71 on a pistol).
    The last joint has no child bone to aim and stays in line with the one before it.
    """
    src = posed(src_mesh)
    for side in ("l", "r"):
        dst = posed(dst_mesh, rc)
        log(f"align check {side}: upper arm {deg(direction(src, 'upperarm_' + side, 'lowerarm_' + side), direction(dst, 'upperarm_' + side, 'lowerarm_' + side)):.1f}, "
            f"forearm {deg(direction(src, 'lowerarm_' + side, 'hand_' + side), direction(dst, 'lowerarm_' + side, 'hand_' + side)):.1f} deg off (0 = our pose maths agrees with the retargeter's)")
        for f in ("thumb", "index", "middle", "ring", "pinky"):
            b = [f"{f}_0{k}_{side}" for k in (1, 2, 3)]
            line = []
            for k in (0, 1):
                dst = posed(dst_mesh, rc)
                have, want = direction(dst, b[k], b[k + 1]), direction(src, b[k], b[k + 1])
                before = deg(have, want)
                r = dst(b[k])[1]
                q_local = qmul(qmul(r.inversed(), between(have, want)), r)
                old = rc.get_rotation_offset_for_retarget_pose_bone(b[k], TGT)
                rc.set_rotation_offset_for_retarget_pose_bone(b[k], qmul(old, q_local), TGT)
                dst = posed(dst_mesh, rc)
                line.append(f"{before:.0f} -> {deg(direction(dst, b[k], b[k + 1]), want):.0f}")
            log(f"finger {f}_{side}: degrees off the game's rest pose, joint 1 {line[0]}, joint 2 {line[1]}")


# The retargeted foot goal lands lower than the game's ankle by this much with a
# zero static offset (measured in game 2026-12-12 on Rex: offsets -2.6, 0 and +5 cm
# put the ankle 6.5, 3.9 and -1.2 cm below the game's, so the offset is world Z
# with slope 1 and this drop is constant).
IK_GOAL_DROP = 3.9


def ankle_height(mesh, bone):
    """Height of a bone in the mesh's reference pose. Both reference poses stand on
    Z = 0 (the game body's export and every converted avatar), so this is the
    ankle's height above the sole."""
    pose = unreal.AnimPoseExtensions.get_reference_pose(mesh.skeleton)
    return unreal.AnimPoseExtensions.get_bone_pose(pose, bone, unreal.AnimPoseSpaces.WORLD).translation.z


def main():
    args = sys.argv[1:]
    name = args[0] if args else "Rex"
    hands_to_source = float(args[1]) if len(args) > 1 else 1.0
    folder = f"{ROOT}/{name}"
    proxy = unreal.load_asset(PROXY)
    mesh = unreal.load_asset(f"{folder}/{name}.{name}") if unreal.EditorAssetLibrary.does_asset_exist(f"{folder}/{name}") else None
    if not mesh:
        for path in unreal.EditorAssetLibrary.list_assets(folder, recursive=False):
            a = unreal.load_asset(path)
            if isinstance(a, unreal.SkeletalMesh):
                mesh = a
                log(f"avatar mesh: {path}")
                break
    if not proxy or not mesh:
        log(f"missing proxy ({proxy}) or avatar mesh ({mesh})")
        return
    src = make_rig("IKR_GameBody", ROOT + "/Shared", proxy)
    dst = make_rig(f"IKR_{name}", folder, mesh)

    rtg = fresh(f"RTG_{name}", folder, unreal.IKRetargeter, unreal.IKRetargetFactory())
    rc = unreal.IKRetargeterController.get_controller(rtg)
    rc.set_ik_rig(unreal.RetargetSourceOrTarget.SOURCE, src)
    rc.set_ik_rig(unreal.RetargetSourceOrTarget.TARGET, dst)
    try:
        rc.set_preview_mesh(unreal.RetargetSourceOrTarget.SOURCE, proxy)
        rc.set_preview_mesh(unreal.RetargetSourceOrTarget.TARGET, mesh)
    except Exception as e:  # noqa: BLE001
        log(f"preview meshes: {e}")
    rc.auto_map_chains(unreal.AutoMapChainType.EXACT, True)
    # The avatar's reference pose need not match the game's (T versus A pose):
    # align the target's retarget pose to the source's bone directions.
    try:
        rc.auto_align_all_bones(unreal.RetargetSourceOrTarget.TARGET)
        log("auto-aligned the target retarget pose")
    except Exception as e:  # noqa: BLE001
        log(f"auto align failed: {e}")
    align_fingers(rc, proxy, mesh)
    apply_lean(rc, mesh, name)
    apply_root_lift(rc, name)
    for ch in unreal.IKRigController.get_controller(dst).get_retarget_chains():
        cn = ch.get_editor_property("chain_name")
        srcn = rc.get_source_chain(cn)
        s = rc.get_retarget_chain_settings(cn)
        goal = ch.get_editor_property("ik_goal_name")
        dctl = unreal.IKRigController.get_controller(dst)
        end = str(dctl.get_retarget_chain_end_bone(cn))
        if any(f in str(cn) for f in ("Thumb", "Index", "Middle", "Ring", "Pinky")):
            # Joint for joint. The default mixes neighbouring joints by how far along the
            # finger they sit, which took another 16 degrees off the second joint's curl.
            fk = s.get_editor_property("fk")
            fk.set_editor_property("rotation_mode", unreal.RetargetRotationMode.ONE_TO_ONE)
            s.set_editor_property("fk", fk)
            rc.set_retarget_chain_settings(cn, s)
            log(f"finger chain {cn}: one to one")
            continue
        if str(cn) == "Neck":
            # The game's neck is two bones (neck_01, neck_02), an avatar's often one. The
            # default mapping gave that one bone only neck_01's turn: the head then swivelled
            # on a neck that hardly moved (the user, in VR, 2026-12-16). Mapped from the end,
            # it gets neck_02's, which holds the whole neck's turn.
            fk = s.get_editor_property("fk")
            fk.set_editor_property("rotation_mode", unreal.RetargetRotationMode.ONE_TO_ONE_REVERSED)
            s.set_editor_property("fk", fk)
            rc.set_retarget_chain_settings(cn, s)
            log(f"neck chain {cn} <- {srcn}: one to one from the end")
            continue
        if goal and str(goal) != "None" and "Leg" in str(cn):
            # Feet on the floor. Both leg chains end at the ankle now; the goal
            # is the game's ankle, lowered by how much lower the avatar's ankle
            # sits above its sole (Rex 5.7 cm against the game's 8.3). With FK
            # legs the soles had ended 2 to 8 cm below the floor.
            ik = s.get_editor_property("ik")
            ik.set_editor_property("enable_ik", True)
            dz = ankle_height(mesh, end) - ankle_height(proxy, "foot_l" if end.endswith("_l") else "foot_r") + IK_GOAL_DROP
            try:
                ik.set_editor_property("static_offset", unreal.Vector(0.0, 0.0, dz))
            except Exception as e:  # noqa: BLE001
                log(f"chain {cn}: static offset failed: {e}")
            s.set_editor_property("ik", ik)
            rc.set_retarget_chain_settings(cn, s)
            log(f"chain {cn} <- {srcn}: IK to the game's ankle, offset {dz:.1f} cm (avatar ankle {ankle_height(mesh, end):.1f}, game {ankle_height(proxy, 'foot_l'):.1f})")
            continue
        if goal and str(goal) != "None":
            ik = s.get_editor_property("ik")
            ik.set_editor_property("enable_ik", True)
            if "Arm" in str(cn) or "Hand" in str(cn):
                # Hands where the game's hands are: that is where it puts weapons and grips.
                ik.set_editor_property("blend_to_source", hands_to_source)
            s.set_editor_property("ik", ik)
            rc.set_retarget_chain_settings(cn, s)
        log(f"chain {cn} <- {srcn}, goal {goal}")
    unreal.EditorAssetLibrary.save_loaded_asset(rtg, False)

    abp = unreal.ItR2AvatarToolsLibrary.make_retarget_anim_blueprint(mesh, rtg, folder, f"ABP_{name}")
    log(f"anim blueprint: {abp.get_path_name() if abp else 'FAILED'}")
    dyn = read_dynamics(name)
    if abp and dyn:
        added = unreal.ItR2AvatarToolsLibrary.add_dynamic_chains(abp, dyn, DYN_SPRING, DYN_LAG)
        log(f"dynamics: {added} chains added")
        if not added:
            abp = None
            log("anim blueprint: FAILED (dynamics)")
    if abp:
        # Face bones the mod turns (jaw with the voice, eyes looking around), where the avatar has them.
        turns = unreal.ItR2AvatarToolsLibrary.add_bone_turns(abp, ["Jaw", "Eye_L", "Eye_R"])
        log(f"face bone turns: {turns}")
    # The same arm nodes as a post-process pass for the game's own (hidden) body, so what
    # it carries on its arms (knife, pouch, arm patch) follows the elbows too.
    arms = unreal.ItR2AvatarToolsLibrary.make_retarget_anim_blueprint(proxy, None, ROOT + "/Shared", "ABP_BodyArms")
    log(f"body arms blueprint: {arms.get_path_name() if arms else 'FAILED'}")
    log("done")


main()
