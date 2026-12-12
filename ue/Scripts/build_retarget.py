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
    for ch in unreal.IKRigController.get_controller(dst).get_retarget_chains():
        cn = ch.get_editor_property("chain_name")
        srcn = rc.get_source_chain(cn)
        s = rc.get_retarget_chain_settings(cn)
        goal = ch.get_editor_property("ik_goal_name")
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
