#!/bin/bash
# Copy the cooked paks, the ItR2Avatar mod and the slots files into the game copy.
S=/mnt/c/dev/itr2-mod/ue/IntoTheRadius2/Saved/StagedBuilds/Windows/IntoTheRadius2/Content/Paks
G=/mnt/c/dev/itr2-mod/game/IntoTheRadius2
D=$G/Content/Paks/~mods
declare -A NAMES=([100]=ItR2Avatars-Shared [101]=ItR2Avatar-Rex [102]=ItR2Avatar-RexFTSPSlessmaterialslots [103]=ItR2Avatar-VoltexRex)
rm -f $D/pakchunk1*-ItR2*
for c in "${!NAMES[@]}"; do for e in pak ucas utoc; do cp $S/pakchunk$c-Windows.$e "$D/pakchunk$c-${NAMES[$c]}-Windows_P.$e"; done; done
rm -rf $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar; cp -r /mnt/c/git/ItR2-Mods/ue4ss/ItR2Avatar $G/Binaries/Win64/ue4ss/Mods/
mkdir -p $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar/avatars
for n in Rex RexFTSPSlessmaterialslots VoltexRex; do cp /mnt/c/dev/itr2-mod/avatars/$n.slots.txt $G/Binaries/Win64/ue4ss/Mods/ItR2Avatar/avatars/; done
ls $D
