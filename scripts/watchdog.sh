#!/bin/bash
# usage: watchdog.sh <launch log> <ue4ss log> "<regex>@<seconds>;<regex>@<seconds>;..."
# Each regex must appear in the UE4SS log within <seconds> of game start, in order; otherwise kill our game PID.
LOG=$1; U=$2; MS=$3
OLD=$(grep -o "PID [0-9]* started" "$LOG" 2>/dev/null | tail -1 | cut -d" " -f2)
for i in $(seq 60); do PID=$(grep -o 'PID [0-9]* started' "$LOG" 2>/dev/null | tail -1 | cut -d' ' -f2); [ -n "$PID" ] && [ "$PID" != "$OLD" ] && break; PID=; sleep 1; done
[ -z "$PID" ] && exit 0
T0=$(date +%s)
IFS=';' read -ra STEPS <<< "$MS"
for st in "${STEPS[@]}"; do
  re=${st%@*}; dl=${st##*@}
  while true; do
    tasklist.exe /FI "PID eq $PID" 2>/dev/null | grep -q " $PID " || exit 0
    if tr -d '\r' < "$U" 2>/dev/null | grep -q -E "$re"; then echo "watchdog: '$re' at +$(( $(date +%s)-T0 ))s" >> "$LOG"; break; fi
    if [ $(( $(date +%s)-T0 )) -gt $dl ]; then
      echo "watchdog: STALL, '$re' not seen by +${dl}s; killing PID $PID" >> "$LOG"
      taskkill.exe /PID $PID /F >> "$LOG" 2>&1; exit 1
    fi
    sleep 2
  done
done
