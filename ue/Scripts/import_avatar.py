"""Headless avatar import for the ItR2 cooking project (UnrealEditor-Cmd -run=pythonscript).

Imports a .glb (made by tools/navatar_to_gltf.py) as a skeletal mesh under
/Game/Mods/ItR2Avatars/<Name>, and makes sure a PrimaryAssetLabel puts that
folder in chunk 100, so packaging writes pakchunk100-Windows.{pak,utoc,ucas}
holding only our assets.

usage (paths for the editor):
  UnrealEditor-Cmd.exe <project> -run=pythonscript -script="import_avatar.py <file.glb> <Name>"
"""
import sys

import unreal

ROOT = "/Game/Mods/ItR2Avatars"
SHARED = ROOT + "/Shared"
WHITE = "/Engine/EngineResources/WhiteSquareTexture.WhiteSquareTexture"
MANIFEST_DIR = None  # set from the glb's folder in main()


def log(msg):
    unreal.log("[ItR2Import] " + msg)


def ensure_shared_labels():
    """Chunk 100: only the shared folders. A label at the root would also take in
    every avatar's folder (labels cover subfolders), so it is removed."""
    root_label = ROOT + "/Label_ItR2Avatars"
    if unreal.EditorAssetLibrary.does_asset_exist(root_label):
        unreal.EditorAssetLibrary.delete_asset(root_label)
        log("removed the root label")
    for folder in ("Shared", "GameBodyProxy"):
        if unreal.EditorAssetLibrary.does_directory_exist(ROOT + "/" + folder):
            ensure_label(ROOT + "/" + folder, "Label_" + folder, 100, 100)


def ensure_label(folder=ROOT, asset="Label_ItR2Avatars", chunk=100, priority=100):
    """Chunk 100 holds the shared assets (stand-in rig, master material); each
    avatar's folder gets its own label and chunk (101, 102, ...) so it ships as
    its own pak, which a player installs only for the avatars they want."""
    path = folder + "/" + asset
    if unreal.EditorAssetLibrary.does_asset_exist(path):
        label = unreal.EditorAssetLibrary.load_asset(path)
    else:
        factory = unreal.DataAssetFactory()
        factory.set_editor_property("data_asset_class", unreal.PrimaryAssetLabel)
        label = unreal.AssetToolsHelpers.get_asset_tools().create_asset(asset, folder, unreal.PrimaryAssetLabel, factory)
    rules = label.get_editor_property("rules")
    rules.set_editor_property("chunk_id", chunk)
    rules.set_editor_property("priority", priority)
    rules.set_editor_property("cook_rule", unreal.PrimaryAssetCookRule.ALWAYS_COOK)
    # Not recursive: dependencies outside our folder (the Interchange glTF
    # materials) are already in the game and must not be overridden by our pak.
    rules.set_editor_property("apply_recursively", False)
    label.set_editor_property("rules", rules)
    label.set_editor_property("label_assets_in_my_directory", True)
    unreal.EditorAssetLibrary.save_loaded_asset(label)
    log("label saved: " + path)


def ensure_master(name, masked):
    """Our own master material, flagged for skeletal meshes, so its shaders are
    compiled by our cook and travel in our pak. The Interchange glTF masters the
    importer uses by default are in the game, but without skinned-mesh shaders,
    which crashed the renderer (stage 0, mesh6/mesh7)."""
    path = SHARED + "/" + name
    if unreal.EditorAssetLibrary.does_asset_exist(path):
        return unreal.EditorAssetLibrary.load_asset(path)
    mel = unreal.MaterialEditingLibrary
    mat = unreal.AssetToolsHelpers.get_asset_tools().create_asset(name, SHARED, unreal.Material, unreal.MaterialFactoryNew())
    mat.set_editor_property("two_sided", True)
    mat.set_editor_property("used_with_skeletal_mesh", True)
    mat.set_editor_property("used_with_morph_targets", True)
    if masked:
        mat.set_editor_property("blend_mode", unreal.BlendMode.BLEND_MASKED)
    tex = mel.create_material_expression(mat, unreal.MaterialExpressionTextureSampleParameter2D, -700, 0)
    tex.set_editor_property("parameter_name", "BaseColorTexture")
    tex.set_editor_property("texture", unreal.load_asset(WHITE))
    tint = mel.create_material_expression(mat, unreal.MaterialExpressionVectorParameter, -700, 300)
    tint.set_editor_property("parameter_name", "BaseColorFactor")
    tint.set_editor_property("default_value", unreal.LinearColor(1.0, 1.0, 1.0, 1.0))
    mul = mel.create_material_expression(mat, unreal.MaterialExpressionMultiply, -350, 0)
    mel.connect_material_expressions(tex, "RGB", mul, "A")
    mel.connect_material_expressions(tint, "", mul, "B")
    mel.connect_material_property(mul, "", unreal.MaterialProperty.MP_BASE_COLOR)
    rough = mel.create_material_expression(mat, unreal.MaterialExpressionConstant, -350, 200)
    rough.set_editor_property("r", 0.8)
    mel.connect_material_property(rough, "", unreal.MaterialProperty.MP_ROUGHNESS)
    if masked:
        mel.connect_material_property(tex, "A", unreal.MaterialProperty.MP_OPACITY_MASK)
    mel.recompile_material(mat)
    unreal.EditorAssetLibrary.save_loaded_asset(mat)
    log("master material created: " + path)
    return mat


def replace_materials(dest):
    """Swap every imported Interchange material instance for one parented to our master."""
    mel = unreal.MaterialEditingLibrary
    tools = unreal.AssetToolsHelpers.get_asset_tools()
    for a in unreal.EditorAssetLibrary.list_assets(dest, recursive=False):
        skm = unreal.EditorAssetLibrary.load_asset(a)
        if not isinstance(skm, unreal.SkeletalMesh):
            continue
        mats = skm.get_editor_property("materials")
        old = []
        slot_textures = []
        for i, sm in enumerate(mats):
            mi = sm.get_editor_property("material_interface")
            slot = str(sm.get_editor_property("material_slot_name"))
            tex, color, masked = None, unreal.LinearColor(1, 1, 1, 1), False
            if isinstance(mi, unreal.MaterialInstanceConstant):
                parent = mi.get_editor_property("parent")
                pname = parent.get_name() if parent else ""
                masked = ("Mask" in pname) or ("Blend" in pname)
                for tp in mi.get_editor_property("texture_parameter_values"):
                    if str(tp.get_editor_property("parameter_info").get_editor_property("name")) == "BaseColorTexture":
                        tex = tp.get_editor_property("parameter_value")
                for vp in mi.get_editor_property("vector_parameter_values"):
                    if str(vp.get_editor_property("parameter_info").get_editor_property("name")) == "BaseColorFactor":
                        color = vp.get_editor_property("parameter_value")
                if mi.get_path_name().startswith(dest + "/"):
                    old.append(mi.get_path_name())
            slot_textures.append((slot, tex))
            master = ensure_master("M_ItR2Avatar_Masked" if masked else "M_ItR2Avatar", masked)
            new_path = dest + "/MI_" + slot
            if unreal.EditorAssetLibrary.does_asset_exist(new_path):
                unreal.EditorAssetLibrary.delete_asset(new_path)
            new = tools.create_asset("MI_" + slot, dest, unreal.MaterialInstanceConstant, unreal.MaterialInstanceConstantFactoryNew())
            new.set_editor_property("parent", master)
            if tex:
                mel.set_material_instance_texture_parameter_value(new, "BaseColorTexture", tex)
            mel.set_material_instance_vector_parameter_value(new, "BaseColorFactor", color)
            mel.update_material_instance(new)
            unreal.EditorAssetLibrary.save_loaded_asset(new)
            sm.set_editor_property("material_interface", new)
            mats[i] = sm
            log("slot %d %s -> %s (masked=%s, texture=%s)" % (i, slot, new.get_path_name(), masked, tex.get_name() if tex else None))
        skm.set_editor_property("materials", mats)
        unreal.EditorAssetLibrary.save_loaded_asset(skm)
        # Slot -> texture list for the runtime mod: materials cooked by stock
        # UE 5.5 do not load in the game, so it rebuilds them from game
        # materials plus these (cooked) textures.
        if MANIFEST_DIR:
            path = "%s/%s.slots.txt" % (MANIFEST_DIR, skm.get_name())
            with open(path, "w") as out:
                out.write("# slot name texture  (for %s)\n" % skm.get_path_name())
                for i, (slot, tex) in enumerate(slot_textures):
                    out.write("%d %s %s\n" % (i, slot, tex.get_path_name() if tex else "-"))
            log("slot manifest written: " + path)
        for p in old:
            ok = unreal.EditorAssetLibrary.delete_asset(p)
            log("removed Interchange instance %s: %s" % (p, ok))


def import_glb(filename, name):
    dest = ROOT + "/" + name
    task = unreal.AssetImportTask()
    task.set_editor_property("filename", filename)
    task.set_editor_property("destination_path", dest)
    task.set_editor_property("automated", True)
    task.set_editor_property("replace_existing", True)
    task.set_editor_property("save", True)
    unreal.AssetToolsHelpers.get_asset_tools().import_asset_tasks([task])
    paths = list(task.get_editor_property("imported_object_paths") or [])
    log("imported %d objects" % len(paths))
    for p in paths:
        log("  " + p)
    for a in unreal.EditorAssetLibrary.list_assets(dest, recursive=True):
        obj = unreal.EditorAssetLibrary.load_asset(a)
        log("  asset %s (%s)" % (a, obj.get_class().get_name() if obj else "?"))
    unreal.EditorAssetLibrary.save_directory(dest)
    replace_materials(dest)
    for a in unreal.EditorAssetLibrary.list_assets(ROOT, recursive=True):
        obj = unreal.EditorAssetLibrary.load_asset(a)
        log("  final %s (%s)" % (a, obj.get_class().get_name() if obj else "?"))


def main():
    args = sys.argv[1:]
    if args[:1] == ["--label-only"]:
        ensure_shared_labels()
        if len(args) > 2:
            ensure_label(ROOT + "/" + args[1], "Label_" + args[1], int(args[2]), 200)
        return
    if len(args) < 2:
        log("usage: import_avatar.py <file.glb> <Name>")
        return
    global MANIFEST_DIR
    import os
    MANIFEST_DIR = os.path.dirname(args[0])
    ensure_shared_labels()
    import_glb(args[0], args[1])
    if len(args) > 2 and int(args[2]) != 100:
        ensure_label(ROOT + "/" + args[1], "Label_" + args[1], int(args[2]), 200)
    log("done")


main()
