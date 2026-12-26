#!/bin/bash
# One zip per mod, each complete by itself: C:\dev\itr2-mod\package\ItR2-<Mod>-<version>.zip.
# The mod manager installs them, and they can be dragged into the game folder by hand: the top
# folder in the zip is the game's own. No settings.txt, avatars.txt or mods.txt inside: those
# are the player's. Each mod is switched on by its enabled.txt.
# UE4SS and the shared avatar pak come from the last full package, the mods from this checkout.
set -e
R=/mnt/c/git/ItR2-Mods; P=/mnt/c/dev/itr2-mod/package
BASE=${BASE:-$P/ItR2Mods-20261219a.zip}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
unzip -q "$BASE" -d "$T/base"; B=$T/base/ItR2Mods/IntoTheRadius2; W=Binaries/Win64; MODS=$W/ue4ss/Mods
pack() { # checkout, mod folder, name in the zip's name
    local v zip o m
    v=$(sed -n 's/^local VERSION = "\(.*\)".*/\1/p' "$1/ue4ss/$2/Scripts/main.lua"); [ -n "$v" ] || { echo "$2 has no version"; exit 1; }
    zip=$P/ItR2-$3-$v.zip; [ ! -e "$zip" ] || { echo "$zip exists: raise the version"; return; }
    o=$T/$2/IntoTheRadius2; m=$o/$MODS/$2; mkdir -p "$m"
    cp -r "$B/$W/dwmapi.dll" "$o/$W/"; cp -r "$B/$W/ue4ss/"{UE4SS.dll,UE4SS-settings.ini,LICENSE,UE4SS_SDK_Backends} "$o/$W/ue4ss/"; cp -r "$B/$MODS/shared" "$o/$MODS/"
    cp -r "$1/ue4ss/$2/Scripts" "$1/ue4ss/$2/mod.json" "$m/"; rm -f "$m/Scripts/harness.lua"; : > "$m/enabled.txt"
    for f in README.md avatars.default.txt settings.default.txt paw-slots.txt; do [ ! -f "$1/ue4ss/$2/$f" ] || cp "$1/ue4ss/$2/$f" "$m/"; done
    cp $R/package/HOW-TO-INSTALL.md "$m/"
    # Avatars (0.2.5): only the shared pak (the game body stand-in, materials, arm blueprint). No
    # avatars ship; players make their own with the avatar kit (scripts/package-kit.py).
    if [ "$2" = ItR2Avatar ]; then mkdir -p "$o/Content/Paks/~mods"; cp "$B/Content/Paks/~mods/"pakchunk100-* "$o/Content/Paks/~mods/"; fi
    # SteppyBoi (0.1.0): its own pak, the giant paw (cut from the Rex avatar by tools/crop_leg.py,
    # cooked as chunk 104), taken from the test copy where it was last tested.
    if [ "$2" = ItR2SteppyBoi ]; then mkdir -p "$o/Content/Paks/~mods"; cp /mnt/c/dev/itr2-mod/game/IntoTheRadius2/Content/Paks/~mods/pakchunk104-ItR2SteppyBoi-Paw-* "$o/Content/Paks/~mods/"; fi
    find "$m" -type f \( -name '*.md' -o -name '*.default.txt' -o -name mod.json \) -exec sed -i 's/\r*$/\r/' {} +
    if find "$o" -name settings.txt -o -name avatars.txt -o -name mods.txt -o -name harness.lua -o -name '*.slots.txt' -o -name 'pakchunk10[1-35-9]*' | grep .; then echo "must not ship"; exit 1; fi
    ( cd "$T/$2" && zip -q -r -X "$zip" IntoTheRadius2 ); ls -la "$zip"
}
pack $R ItR2Avatar Avatars; pack $R ItR2VisualCues VisualCues; pack $R ItR2BedFix BedFix; pack $R ItR2CrashFix CrashFix; pack $R ItR2SteppyBoi SteppyBoi
