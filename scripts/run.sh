#!/bin/bash
# usage: run.sh <tag> <timeoutSec> <game args...>
TAG=$1; TO=$2; shift 2; ARGS="$*"
L=/mnt/c/dev/cnf-home/gpu.lock; Q=/mnt/c/dev/cnf-home/gpu.queue/user
LOG=/mnt/c/dev/itr2-mod/logs/launch-$TAG.log
while true; do
  if [ -e "$Q" ]; then echo "user paused launches; not launching" | tee -a $LOG; exit 3; fi
  if mkdir $L 2>/dev/null; then touch $L/itr2; break; fi
  sleep 10
done
echo "lock taken $(date -Is)" >> $LOG
powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\dev\itr2-mod\scripts\launch.ps1' -GameArgs "$ARGS" -TimeoutSec $TO -Tag $TAG 2>&1 | tr -d '\r' >> $LOG
rm -f $L/itr2; rmdir $L; echo "lock released $(date -Is)" >> $LOG
# Compare user saves with the backup
B=$(cat /mnt/c/dev/itr2-mod/savebackup/latest.path)
( cd /mnt/c/Users/$WINUSER/Documents/My\ Games && find IntoTheRadius2 -type f -exec sha256sum {} + | sed 's#IntoTheRadius2#./MyGames#' ) > /tmp/claude-1000/s/158212045074/scratchpad/mg-now.sha
grep MyGames /mnt/c/dev/itr2-mod/savebackup/latest.sha256 | sort -k2 > /tmp/claude-1000/s/158212045074/scratchpad/mg-old.sha
sort -k2 /tmp/claude-1000/s/158212045074/scratchpad/mg-now.sha | diff - /tmp/claude-1000/s/158212045074/scratchpad/mg-old.sha > /dev/null && echo "saves unchanged" >> $LOG || {
  echo "saves changed by the run; restoring from $B" >> $LOG
  sort -k2 /tmp/claude-1000/s/158212045074/scratchpad/mg-now.sha | diff - /tmp/claude-1000/s/158212045074/scratchpad/mg-old.sha | grep '^[<>]' | awk '{print $3}' | sort -u | while read f; do
    rel=${f#./MyGames/}; if [ -f "$B/MyGames/$rel" ]; then cp -a "$B/MyGames/$rel" "/mnt/c/Users/$WINUSER/Documents/My Games/IntoTheRadius2/$rel"; echo "  restored $rel" >> $LOG; else Q2=/mnt/c/dev/itr2-mod/savequarantine/$TAG; mkdir -p "$Q2/$(dirname "$rel")"; mv "/mnt/c/Users/$WINUSER/Documents/My Games/IntoTheRadius2/$rel" "$Q2/$rel"; echo "  NEW FILE moved to $Q2/$rel" >> $LOG; fi
    case "$rel" in Settings.ini|ConfigReport.ini) ;; *) echo "  !!! SAVE DATA CHANGED: $rel (restored)" >> $LOG ;; esac
  done; }
tail -5 $LOG
