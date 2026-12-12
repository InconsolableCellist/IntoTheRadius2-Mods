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
    chains = c.get_retarget_chains()
    log(f"{name}: root {c.get_retarget_root()}, {len(chains)} chains: " + ", ".join(chain_desc(c, ch) for ch in chains))
    unreal.EditorAssetLibrary.save_loaded_asset(rig, False)
    return rig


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
    apply_lean(rc, mesh, name)
    for ch in unreal.IKRigController.get_controller(dst).get_retarget_chains():
        cn = ch.get_editor_property("chain_name")
        srcn = rc.get_source_chain(cn)
        s = rc.get_retarget_chain_settings(cn)
        goal = ch.get_editor_property("ik_goal_name")
        dctl = unreal.IKRigController.get_controller(dst)
        end = str(dctl.get_retarget_chain_end_bone(cn))
        if goal and str(goal) != "None" and "Leg" in str(cn) and not end.startswith("ball"):
            # The game's leg chains end at the toes (ball_l/r) and their IK goal
            # sits there. An avatar without toe bones ends its chain at the foot,
            # and IK would put its ankle where the game's toes are: the feet,
            # and the pelvis with them, ended up 10 cm ahead of the body. FK
            # legs land the feet where the game's are.
            ik = s.get_editor_property("ik")
            ik.set_editor_property("enable_ik", False)
            s.set_editor_property("ik", ik)
            rc.set_retarget_chain_settings(cn, s)
            log(f"chain {cn} <- {srcn}: ends at {end}, not the toes; IK off")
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
    log("done")


main()
