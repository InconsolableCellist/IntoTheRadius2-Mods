#!/bin/bash
# usage: lockrun.sh <tag> <command...>  -- runs a command (editor, cook) under the shared GPU lock
TAG=$1; shift
L=/mnt/c/dev/cnf-home/gpu.lock; Q=/mnt/c/dev/cnf-home/gpu.queue/user
LOG=/mnt/c/dev/itr2-mod/logs/lockrun-$TAG.log
while true; do
  if [ -e "$Q" ]; then echo "user paused launches; not launching" | tee -a $LOG; exit 3; fi
  if mkdir $L 2>/dev/null; then touch $L/itr2; break; fi
  sleep 10
done
echo "lock taken $(date -Is): $*" >> $LOG
"$@" >> $LOG 2>&1; rc=$?
rm -f $L/itr2; rmdir $L; echo "exit $rc; lock released $(date -Is)" >> $LOG
exit $rc
