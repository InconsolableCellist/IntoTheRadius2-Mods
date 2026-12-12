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


def log(msg):
    unreal.log("[ItR2Import] " + msg)


def ensure_label():
    path = ROOT + "/Label_ItR2Avatars"
    if unreal.EditorAssetLibrary.does_asset_exist(path):
        label = unreal.EditorAssetLibrary.load_asset(path)
    else:
        factory = unreal.DataAssetFactory()
        factory.set_editor_property("data_asset_class", unreal.PrimaryAssetLabel)
        label = unreal.AssetToolsHelpers.get_asset_tools().create_asset("Label_ItR2Avatars", ROOT, unreal.PrimaryAssetLabel, factory)
    rules = label.get_editor_property("rules")
    rules.set_editor_property("chunk_id", 100)
    rules.set_editor_property("priority", 100)
    rules.set_editor_property("cook_rule", unreal.PrimaryAssetCookRule.ALWAYS_COOK)
    # Not recursive: dependencies outside our folder (the Interchange glTF
    # materials) are already in the game and must not be overridden by our pak.
    rules.set_editor_property("apply_recursively", False)
    label.set_editor_property("rules", rules)
    label.set_editor_property("label_assets_in_my_directory", True)
    unreal.EditorAssetLibrary.save_loaded_asset(label)
    log("label saved: " + path)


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


def main():
    args = sys.argv[1:]
    if args[:1] == ["--label-only"]:
        ensure_label()
        return
    if len(args) < 2:
        log("usage: import_avatar.py <file.glb> <Name>")
        return
    ensure_label()
    import_glb(args[0], args[1])
    log("done")


main()
