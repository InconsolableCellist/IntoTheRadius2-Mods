#!/bin/bash
# One zip per mod, each complete by itself: C:\dev\itr2-mod\package\ItR2-<Mod>-<version>.zip.
# The mod manager installs them, and they can be dragged into the game folder by hand: the top
# folder in the zip is the game's own. No settings.txt, avatars.txt or mods.txt inside: those
# are the player's. Each mod is switched on by its enabled.txt.
# UE4SS and the cooked avatars come from the last full package, the mods from the two checkouts
# (the avatar mod from this one; the copy beside VisualCues is older).
set -e
R=/mnt/c/git/ItR2-Mods; V=/mnt/c/git/ItR2-Mods-visualcues; P=/mnt/c/dev/itr2-mod/package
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
    for f in README.md avatars.default.txt; do [ ! -f "$1/ue4ss/$2/$f" ] || cp "$1/ue4ss/$2/$f" "$m/"; done
    cp $R/package/HOW-TO-INSTALL.md "$m/"
    if [ "$2" = ItR2Avatar ]; then cp -r "$B/$MODS/ItR2Avatar/avatars" "$m/"; mkdir -p "$o/Content/Paks"; cp -r "$B/Content/Paks/~mods" "$o/Content/Paks/"; fi
    find "$m" -type f \( -name '*.md' -o -name '*.default.txt' -o -name mod.json \) -exec sed -i 's/\r*$/\r/' {} +
    if find "$o" -name settings.txt -o -name avatars.txt -o -name mods.txt -o -name harness.lua | grep .; then echo "must not ship"; exit 1; fi
    ( cd "$T/$2" && zip -q -r -X "$zip" IntoTheRadius2 ); ls -la "$zip"
}
pack $R ItR2Avatar Avatars; pack $V ItR2VisualCues VisualCues; pack $V ItR2BedFix BedFix; pack $V ItR2CrashFix CrashFix
