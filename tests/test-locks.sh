#!/usr/bin/env bash
# The lock of the day folders where flock answers as on an NFS mount, and where flock fails: a submit shares the lock,
# the packer takes it alone, and a lock flock cannot take ends the run with the lock file named and no job submitted.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
L=$XDG_STATE_HOME/slurmctl/logs work=$(pwd -P)
table "$STUBS/squeue.db" JobArrayID ArrayJobID JobID SubmitTime STDOUT
table "$STUBS/sacct.db" JobID JobIDRaw State End JobName WorkDir SubmitLine
rows "$STUBS/sacct.db" "5001|5001|FAILED|2026-05-04T10:00:00|j|$work|sbatch --wrap=true"
# flock answers for a descriptor as an NFS mount does: status 65 for a shared lock on one not open for reading and for
# an exclusive lock on one not open for writing; with FLOCK_FAILS=always for every lock on a descriptor, and with
# FLOCK_FAILS=waiting for each it would wait for
FLOCK=$(command -v flock) RMDIR=$(command -v rmdir)
cat >"$SANDBOX/bin/flock" <<'EOF'
#!/usr/bin/env bash
fd=${!#} mode=x waits=1 open=
if [[ $fd =~ ^[0-9]+$ ]] && [ -e "/proc/self/fdinfo/$fd" ]; then
  for a; do case $a in -s) mode=s ;; -n) waits= ;; esac; done
  while read -r k v; do [ "$k" != flags: ] || open=$((8#$v & 3)); done <"/proc/self/fdinfo/$fd"
  case ${FLOCK_FAILS-}:$waits:$mode$open in always:* | waiting:1:* | *:s1 | *:x0)
    echo "flock: $fd: Bad file descriptor" >&2
    exit 65 ;;
  esac
fi
exec "$FLOCK" "$@"
EOF
# sbatch and the rmdir of a day folder note whether another run could take the lock of the day folders then, alone
# and shared
cat >"$SANDBOX/bin/sbatch" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = --help ]; then cat "$HELP_FILE"; exit 0; fi
echo sbatch >>"$STUB_LOG"
"$FLOCK" -n "$L/.days.lock" true; alone=$?
"$FLOCK" -n -s "$L/.days.lock" true; echo "$alone $?" >"$STUBS/probe"
echo 5002
EOF
cat >"$SANDBOX/bin/rmdir" <<'EOF'
#!/usr/bin/env bash
case ${!#} in "$L"/[0-9]*) "$FLOCK" -n "$L/.days.lock" true; alone=$?; "$FLOCK" -n -s "$L/.days.lock" true; echo "$alone $?" >"$STUBS/probe" ;; esac
exec "$RMDIR" "$@"
EOF
chmod +x "$SANDBOX/bin/flock" "$SANDBOX/bin/sbatch" "$SANDBOX/bin/rmdir"
export FLOCK RMDIR L HELP_FILE=$ROOT/tests/sbatch-help.txt
# run COMMAND...: COMMAND, ended after 20 s if it hangs; RC its status, OUT what it printed, ERR its slurmctl: lines
run() {
  OUT=$(timeout 20 "$@" 2>"$SANDBOX/err") && RC=0 || RC=$?
  ERR=$(grep '^slurmctl: ' "$SANDBOX/err" | paste -sd'|')
}
sent() { grep -c '^sbatch' "$STUB_LOG"; }

# the lock file as a run before this one left it
mkdir -p "$L"
: >>"$L/.days.lock"
run "$S" submit -- true
same "a submit on a mount that locks as NFS does prints its job id and no error" "0 5002 " "$RC $OUT $(cat "$SANDBOX/err")"
same "while its job is queued no other run takes the lock of the day folders alone, and another shares it" "1 0" "$(cat "$STUBS/probe")"
check "once the job is queued the lock is free" "$FLOCK" -n "$L/.days.lock" true
mkdir -p "$L/2026-03-31"
echo "out of 1101" >"$L/2026-03-31/1101.out"
SLURM_JOB_ID=9 run "$S" pack logs 1101
same "a packer on such a mount packs the log and removes the emptied day folder" "0 1101.out no" "$RC ${OUT%%$'\t'*} $([ -d "$L/2026-03-31" ] && echo yes || echo no)"
same "while it removes the folder no other run takes the lock of the day folders, alone or shared" "1 1" "$(cat "$STUBS/probe")"

: >"$STUB_LOG"
FLOCK_FAILS=always run "$S" submit -- true
same "a submit whose lock flock cannot take ends with status 1 and names the lock file" "1 slurmctl: cannot lock $L/.days.lock" "$RC $ERR"
FLOCK_FAILS=always run "$S" resubmit 5001
same "so does a resubmit" "1 slurmctl: cannot lock $L/.days.lock" "$RC $ERR"
mkdir -p "$L/2026-04-01"
echo "out of 1102" >"$L/2026-04-01/1102.out"
FLOCK_FAILS=always run "$S" pack logs 1102
same "and the submit of a packer" "1 slurmctl: cannot lock $L/.days.lock" "$RC $ERR"
FLOCK_FAILS=always run "$S" -n submit -- true
check "submit -n takes no lock: it prints the batch command where flock fails" has "$RC $OUT" "0 sbatch --parsable"
same "none of the four submits a job" 0 "$(sent)"
# another run holds the lock alone until the file held goes
(
  exec 9<>"$L/.days.lock"
  "$FLOCK" 9
  : >"$SANDBOX/held"
  while [ -e "$SANDBOX/held" ]; do sleep 0.05; done
) &
holder=$!
while [ ! -e "$SANDBOX/held" ]; do sleep 0.01; done
FLOCK_FAILS=waiting run "$S" submit -- true
rm "$SANDBOX/held"
wait "$holder"
same "a submit that waits for the lock and then cannot take it says both and submits no job" \
  "1 slurmctl: waiting for $L|slurmctl: cannot lock $L/.days.lock 0" "$RC $ERR $(sent)"
finish
