#!/bin/bash
# One package with all our mods: package-mods.sh <name> -> C:\dev\itr2-mod\package\ItR2Mods-<name>.zip
# The mod manager installs it, and it can be unzipped and dragged into the game folder by hand.
# It holds no settings.txt, avatars.txt or mods.txt: those are the player's, and both ways
# leave them alone. Each mod is switched on by its enabled.txt.
# UE4SS and the cooked avatars come from the last full package, the mods from the two checkouts
# (the avatar mod from this one; the copy beside VisualCues is older).
set -e
[ -n "$1" ] || { echo "usage: $0 <name>"; exit 1; }
R=/mnt/c/git/ItR2-Mods; V=/mnt/c/git/ItR2-Mods-visualcues; P=/mnt/c/dev/itr2-mod/package
BASE=${BASE:-$P/ItR2Mods-20261219a.zip}; ZIP=$P/ItR2Mods-$1.zip
[ ! -e "$ZIP" ] || { echo "$ZIP exists"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
unzip -q "$BASE" -d "$T"; O=$T/ItR2Mods; M=$O/IntoTheRadius2/Binaries/Win64/ue4ss/Mods
mv "$M/ItR2Avatar/avatars" "$T/avatars"; rm -rf "$M"/ItR2* "$M/mods.txt"
add() { # checkout, mod
    mkdir -p "$M/$2"
    ( cd "$1/ue4ss/$2" && cp -r Scripts mod.json "$M/$2/"; [ ! -f README.md ] || cp README.md "$M/$2/"; [ ! -f avatars.default.txt ] || cp avatars.default.txt "$M/$2/" )
    rm -f "$M/$2/Scripts/harness.lua"; : > "$M/$2/enabled.txt"
}
add $R ItR2Avatar; mv "$T/avatars" "$M/ItR2Avatar/"; add $V ItR2VisualCues; add $V ItR2BedFix
cp $R/package/README-MODS.md "$O/INSTALL.md"
find "$O" -type f \( -name '*.md' -o -name 'avatars.default.txt' -o -name mod.json \) -exec sed -i 's/\r*$/\r/' {} +
if find "$O" -name settings.txt -o -name avatars.txt -o -name mods.txt -o -name harness.lua | grep .; then echo "must not ship"; exit 1; fi
( cd "$T" && zip -q -r -X "$ZIP" ItR2Mods ); unzip -l "$ZIP" | awk '{print $1, $4}'
