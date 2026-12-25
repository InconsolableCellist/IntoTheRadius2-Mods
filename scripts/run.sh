#!/bin/bash
# usage: [MILESTONES="re@sec;re@sec"] run.sh <tag> <timeoutSec> <game args...>
TAG=$1; TO=$2; shift 2; ARGS="$*"
L=/mnt/c/dev/cnf-home/gpu.lock; Q=/mnt/c/dev/cnf-home/gpu.queue/user
LOG=/mnt/c/dev/itr2-mod/logs/launch-$TAG.log
while true; do
  if [ -e "$Q" ]; then echo "user paused launches; not launching" | tee -a $LOG; exit 3; fi
  if mkdir $L 2>/dev/null; then touch $L/itr2; break; fi
  sleep 10
done
echo "lock taken $(date -Is)" >> $LOG
# The Windows user whose Documents hold the saves (WSL's own user name may differ).
WINUSER=${WINUSER:-$(cmd.exe /c 'echo %USERNAME%' 2>/dev/null | tr -d '\r\n')}
SNAP=/mnt/c/dev/itr2-mod/savebackup/run-$TAG-$(date +%Y%m%d-%H%M%S)
if ! { mkdir -p "$SNAP" && cp -rp "/mnt/c/Users/$WINUSER/Documents/My Games/IntoTheRadius2/." "$SNAP/"; }; then
  echo "save snapshot failed; not launching" | tee -a $LOG; rm -f $L/itr2; rmdir $L; exit 4
fi
U=/mnt/c/dev/itr2-mod/game/IntoTheRadius2/Binaries/Win64/ue4ss/UE4SS.log
rm -f "$U"
# Milestones (env MILESTONES): default = mod loaded within 45 s of start.
/mnt/c/dev/itr2-mod/scripts/watchdog.sh $LOG "$U" "${MILESTONES:-Avatars .* loaded from@45}" &
powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\dev\itr2-mod\scripts\launch.ps1' -GameArgs "$ARGS" -TimeoutSec $TO -Tag $TAG 2>&1 | stdbuf -oL tr -d '\r' >> $LOG
rm -f $L/itr2; rmdir $L; echo "lock released $(date -Is)" >> $LOG
/mnt/c/dev/itr2-mod/scripts/restore.sh "$TAG" "$SNAP" >> $LOG 2>&1
tail -5 $LOG
