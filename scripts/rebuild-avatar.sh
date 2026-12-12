#!/bin/bash
# Re-import one converted avatar into the cook project, rebuild its retarget
# rig and anim blueprint, and mark its slots' blend modes. Usage: <Name> <chunk>

N=$1; C=$2; M=/mnt/c/dev/itr2-mod
cd $M
cp /mnt/c/git/ItR2-Mods/fit/$N.fit.txt avatars/ 2>/dev/null || true
rm -rf ue/IntoTheRadius2/Content/Mods/ItR2Avatars/$N
scripts/lockrun.sh imp-$N cmd.exe /c 'C:\dev\itr2-mod\scripts\ue-import.cmd' $N $N $C >/dev/null || true  # the commandlet exits 1 on asset-registry warnings
grep -q "final /Game/Mods/ItR2Avatars/$N/" logs/lockrun-imp-$N.log || { echo "$N: import failed"; exit 1; }
scripts/lockrun.sh rtg-$N cmd.exe /c 'C:\dev\itr2-mod\scripts\ue-retarget.cmd' $N 1 >/dev/null
tr -d '\r' < logs/lockrun-rtg-$N.log | grep -q 'compile ok' || { echo "$N: anim blueprint did not compile"; exit 1; }
python3 -I /mnt/c/git/ItR2-Mods/tools/slots_alpha.py avatars/$N.glb avatars/$N.slots.txt >/dev/null
echo "$N: imported (chunk $C), retargeted"
