#!/bin/bash
# Builds the install package for players: UE4SS, the ItR2Avatar mod, the
# cooked avatar paks and their slot lists, and INSTALL.md, laid out like the
# game folder. Output: C:\dev\itr2-mod\package\ItR2Avatars (and a zip), or with
# PKG=<name>: package\<name>\ItR2Avatars and package\ItR2Avatars-<name>.zip.
set -e
M=/mnt/c/dev/itr2-mod; R=/mnt/c/git/ItR2-Mods
PD=$M/package${PKG:+/$PKG}; ZIP=$M/package/ItR2Avatars${PKG:+-$PKG}.zip
OUT=$PD/ItR2Avatars; G=$OUT/IntoTheRadius2
U=$(ls $M/downloads/ue4ss-v4.0.0-40/UE4SS_v*.zip)
S=$M/ue/IntoTheRadius2/Saved/StagedBuilds/Windows/IntoTheRadius2/Content/Paks
rm -rf $OUT; mkdir -p $G/Binaries/Win64 $G/Content/Paks/~mods
unzip -q $U -d $G/Binaries/Win64
# Only our mod: the release's sample mods are left out.
( cd $G/Binaries/Win64/ue4ss/Mods && ls | grep -v -x -e shared | xargs rm -rf )
printf 'ItR2Avatar : 1\n' > $G/Binaries/Win64/ue4ss/Mods/mods.txt
cp -r $R/ue4ss/ItR2Avatar $G/Binaries/Win64/ue4ss/Mods/
# The dev harness never ships, nor anything a test run left behind.
( cd $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar && rm -f Scripts/harness.lua status.md sessions.txt session-*.md )
mkdir -p $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar/avatars
declare -A NAMES=([100]=ItR2Avatars-Shared [101]=ItR2Avatar-Rex [102]=ItR2Avatar-RexFTSPSlessmaterialslots [103]=ItR2Avatar-VoltexRex)
for c in "${!NAMES[@]}"; do for e in pak ucas utoc; do cp $S/pakchunk$c-Windows.$e "$G/Content/Paks/~mods/pakchunk$c-${NAMES[$c]}-Windows_P.$e"; done; done
for n in Rex RexFTSPSlessmaterialslots VoltexRex; do cp $M/avatars/$n.slots.txt $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar/avatars/; done
cp $R/package/INSTALL.md $OUT/
# Windows line endings for the files people open in Notepad.
for f in $OUT/INSTALL.md $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar/avatars.txt $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar/settings.txt $G/Binaries/Win64/ue4ss/Mods/mods.txt; do sed -i 's/\r*$/\r/' "$f"; done
# Proof that no dev-harness behaviour ships.
L=$G/Binaries/Win64/ue4ss/Mods/ItR2Avatar/Scripts
echo "packaged Lua: $(ls $L)"
if [ -e $L/harness.lua ]; then echo "harness.lua is in the package"; exit 1; fi
if grep -n -E 'SceneCapture|ExportRenderTarget|"quit"|Continue\(|console\(|spawn_standin|ExecuteConsoleCommand' $L/*.lua; then echo "dev-harness code in the packaged Lua"; exit 1; fi
echo "the only mentions of the dev control file (the gate, inert without harness.lua and C:\\dev\\itr2-mod):"; grep -n -F 'HARNESS_FILE' $L/main.lua
( cd $PD && rm -f $ZIP && zip -q -r $ZIP ItR2Avatars )
find $OUT -type f | sed "s#$OUT/##" | sort
du -sh $OUT $ZIP
