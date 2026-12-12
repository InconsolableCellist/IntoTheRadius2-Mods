#!/bin/bash
# usage: restore.sh <tag>  -- make Documents\My Games\IntoTheRadius2 identical to the after-newgame backup, verify by hash
TAG=${1:-manual}
B="/mnt/c/dev/itr2-mod/savebackup/after-newgame-20261212-091654"
D="/mnt/c/Users/$WINUSER/Documents/My Games/IntoTheRadius2"
Q="/mnt/c/dev/itr2-mod/savequarantine/$TAG"
hashes() { ( cd "$1" && find . -type f -print0 | sort -z | xargs -0 sha256sum ); }
before=$(hashes "$D")
if [ "$before" == "$(hashes "$B")" ]; then echo "restore: already identical to backup"; exit 0; fi
echo "restore: differences before restore:"; diff <(echo "$before") <(hashes "$B") | grep '^[<>]' | sed 's/^/  /'
# files present live but not in the backup -> quarantine (never delete)
( cd "$D" && find . -type f ) | while read -r f; do
  if [ ! -f "$B/$f" ]; then mkdir -p "$Q/$(dirname "$f")"; mv "$D/$f" "$Q/$f"; echo "  moved extra file $f to $Q"; fi
done
cp -r "$B/." "$D/"  # fresh mtimes: the restored copy must look newest to Steam Cloud
if [ "$(hashes "$D")" == "$(hashes "$B")" ]; then echo "restore: VERIFIED identical to $B ($(hashes "$B" | wc -l) files)"; else echo "restore: !!! MISMATCH AFTER RESTORE"; diff <(hashes "$D") <(hashes "$B"); exit 1; fi
