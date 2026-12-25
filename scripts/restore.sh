#!/bin/bash
# usage: restore.sh <tag> <snapshot dir>  -- make Documents\My Games\IntoTheRadius2 identical to the snapshot
# run.sh took just before this run, verify by hash. Never an older backup: the player plays between runs.
TAG=${1:-manual}
B="$2"; [ -n "$B" ] && [ -d "$B" ] || { echo "restore: no snapshot given, nothing touched"; exit 2; }
# The Windows user whose Documents hold the saves (WSL's own user name may differ).
WINUSER=${WINUSER:-$(cmd.exe /c 'echo %USERNAME%' 2>/dev/null | tr -d '\r\n')}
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
cp -rp "$B/." "$D/"
if [ "$(hashes "$D")" == "$(hashes "$B")" ]; then echo "restore: VERIFIED identical to $B ($(hashes "$B" | wc -l) files)"; else echo "restore: !!! MISMATCH AFTER RESTORE"; diff <(hashes "$D") <(hashes "$B"); exit 1; fi
