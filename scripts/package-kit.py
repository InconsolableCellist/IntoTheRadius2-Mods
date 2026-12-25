#!/usr/bin/env python3
"""Builds the avatar kit for players: C:\\dev\\itr2-mod\\package\\ItR2-AvatarKit-<version>.zip.

From this repo: avatar-kit\\ (the scripts and read-me), tools\\ (the converter), ue\\ (the cooking
project, its scripts and the ItR2AvatarTools plugin source). From C:\\dev\\itr2-mod, because none
of it belongs in git: the plugin as built for UE 5.5 (so players need no compiler), Pillow for the
engine's Python (kit-cache\\pylib), the game body's bone list and its stand-in mesh (dumps\\
skel-body-ref.txt, avatars\\GameBodyProxy.glb), and the renderer settings the cook needs so the
pak's shaders match the game (the project's DefaultEngine.ini, without the game's asset path and
the Android file server section). The Unity exporter comes from the After the Fall repo.

usage: python package-kit.py [--folder-only]
"""
import os
import re
import shutil
import sys
import zipfile

R = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEV = r"C:\dev\itr2-mod"
ATF = r"C:\git\AfterTheFall-Mods"
VERSION = open(os.path.join(R, "avatar-kit", "VERSION.txt"), encoding="utf-8").readline().split()[0]
OUT = os.path.join(DEV, "package", f"ItR2-AvatarKit-{VERSION}")
ZIP = OUT + ".zip"


def copy(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(src, dst)


def main():
    if os.path.exists(ZIP) and "--folder-only" not in sys.argv:
        sys.exit(f"{ZIP} exists: raise the version in avatar-kit\\VERSION.txt")
    shutil.rmtree(OUT, ignore_errors=True)
    kit = os.path.join(R, "avatar-kit")
    for n in os.listdir(kit):
        copy(os.path.join(kit, n), os.path.join(OUT, n))
    for n in ("navatar_to_gltf.py", "rig.py", "dynamics.py", "slots_alpha.py"):
        copy(os.path.join(R, "tools", n), os.path.join(OUT, "tools", n))
    proj = os.path.join(OUT, "ue", "IntoTheRadius2")
    copy(os.path.join(R, "ue", "Project", "IntoTheRadius2.uproject"), os.path.join(proj, "IntoTheRadius2.uproject"))
    copy(os.path.join(R, "ue", "Project", "Config", "DefaultGame.ini"), os.path.join(proj, "Config", "DefaultGame.ini"))
    for n in os.listdir(os.path.join(R, "ue", "Scripts")):
        copy(os.path.join(R, "ue", "Scripts", n), os.path.join(proj, "Scripts", n))
    plug = os.path.join(R, "ue", "Plugins", "ItR2AvatarTools")
    for d, _, fs in os.walk(plug):
        for f in fs:
            s = os.path.join(d, f)
            copy(s, os.path.join(proj, "Plugins", "ItR2AvatarTools", os.path.relpath(s, plug)))
    bins = os.path.join(DEV, "ue", "IntoTheRadius2", "Plugins", "ItR2AvatarTools", "Binaries", "Win64")
    for n in ("UnrealEditor-ItR2AvatarTools.dll", "UnrealEditor.modules"):
        copy(os.path.join(bins, n), os.path.join(proj, "Plugins", "ItR2AvatarTools", "Binaries", "Win64", n))

    ini = open(os.path.join(DEV, "ue", "IntoTheRadius2", "Config", "DefaultEngine.ini"), encoding="utf-8").read()
    ini = re.sub(r"^; Copied from the game's DefaultEngine.ini.*?\n(;.*\n)*", "", ini, flags=re.M)
    ini = re.sub(r"^EnvironmentMaskShapesTextureArrayPath=.*\n", "", ini, flags=re.M)
    ini = re.sub(r"\[/Script/AndroidFileServerEditor\.AndroidFileServerRuntimeSettings\][^\[]*", "", ini)
    ini = ("; The game's renderer settings (they decide which shaders the cook compiles for the avatar's\n"
           "; materials) and texture encoding, so the avatar pak matches what Into the Radius 2 expects.\n\n" + ini.strip() + "\n")
    with open(os.path.join(proj, "Config", "DefaultEngine.ini"), "w", encoding="utf-8", newline="\r\n") as f:
        f.write(ini)

    copy(os.path.join(DEV, "dumps", "skel-body-ref.txt"), os.path.join(OUT, "data", "skel-body-ref.txt"))
    copy(os.path.join(DEV, "avatars", "GameBodyProxy.glb"), os.path.join(OUT, "data", "GameBodyProxy.glb"))
    shutil.copytree(os.path.join(DEV, "kit-cache", "pylib"), os.path.join(OUT, "pylib"))
    for d, _, fs in os.walk(os.path.join(OUT, "pylib")):
        if os.path.basename(d) == "__pycache__":
            shutil.rmtree(d)
    copy(os.path.join(ATF, "release", "Avatar Exporter (DoE + AtF).unitypackage"),
         os.path.join(OUT, "unity", "Avatar Exporter (DoE + AtF).unitypackage"))

    # The compiler bakes the engine's header paths into assertion messages, and the launcher
    # installs the engine under the user's profile: blank the Windows user name, same length.
    user = os.environ.get("USERNAME", "")
    if user:
        for d, _, fs in os.walk(OUT):
            for f in fs:
                p = os.path.join(d, f)
                b = open(p, "rb").read()
                n = b
                for enc in ("ascii", "utf-16-le"):
                    for sep in ("\\", "/"):
                        old = (sep + "Users" + sep + user + sep).encode(enc)
                        new = (sep + "Users" + sep + "x" * len(user) + sep).encode(enc)
                        n = re.sub(re.escape(old), lambda _: new, n, flags=re.I)
                if n != b:
                    open(p, "wb").write(n)
                if re.search(re.escape(user.encode()), n, re.I) or re.search(re.escape(user.encode("utf-16-le")), n, re.I):
                    sys.exit(f"must not ship: {p} names the Windows user")

    for d, _, fs in os.walk(OUT):
        for f in fs:
            if f.endswith((".pdb", ".pyc")) or f in ("settings.txt", "harness.lua"):
                sys.exit(f"must not ship: {os.path.join(d, f)}")
    if "--folder-only" in sys.argv:
        print(OUT)
        return
    with zipfile.ZipFile(ZIP, "w", zipfile.ZIP_DEFLATED) as z:
        for d, _, fs in os.walk(OUT):
            for f in sorted(fs):
                p = os.path.join(d, f)
                z.write(p, os.path.join(f"ItR2-AvatarKit-{VERSION}", os.path.relpath(p, OUT)))
    print(ZIP, os.path.getsize(ZIP))


main()
