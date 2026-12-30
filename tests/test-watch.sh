#!/usr/bin/env bash
# watch: a record for each task whose state changed since the last look, until all have ended, and 1 when one did not
# complete.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
mkdir -p "$XDG_CONFIG_HOME/slurmctl" "$SANDBOX/fake"
printf '[watch]\nseconds = 0.01\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
# look N of a watch reads the tables squeue.N and sacct.N, and squeue fails at it when squeue.N is not there
mv "$SANDBOX/bin/squeue" "$SANDBOX/fake/squeue"
cat >"$SANDBOX/bin/squeue" <<'EOF'
#!/usr/bin/env bash
n=$(($(cat "$STUBS/look") + 1))
echo $n >"$STUBS/look"
cp "$STUBS/sacct.$n" "$STUBS/sacct.db"
cp "$STUBS/squeue.$n" "$STUBS/squeue.db" 2>/dev/null || { echo "slurm_load_jobs error: Socket timed out" >&2; exit 1; }
exec "$FAKE" "$@"
EOF
chmod +x "$SANDBOX/bin/squeue"
export FAKE=$SANDBOX/fake/squeue
# look N QUEUE ACCOUNTING: the tables of look N, each a list of TASK:RAW:STATE; - for a squeue that fails
look() {
  local t id raw st
  rm -f "$STUBS/squeue.$1"
  [ "$2" = - ] || table "$STUBS/squeue.$1" JobArrayID ArrayJobID ArrayTaskID JobID State WorkDir
  table "$STUBS/sacct.$1" JobID JobIDRaw State WorkDir SubmitLine
  [ "$2" = - ] || for t in $2; do IFS=: read -r id raw st <<<"$t"; rows "$STUBS/squeue.$1" "$id|${id%%_*}|${id#*_}|$raw|$st|$work"; done
  for t in $3; do IFS=: read -r id raw st <<<"$t"; rows "$STUBS/sacct.$1" "$id|$raw|$st|$work|sbatch x.sh"; done
}
# watched ARG...: "ID STATE" of each record that watch prints, then its exit status; accounting starts as at the first look
watched() {
  local out rc
  echo 0 >"$STUBS/look"
  cp "$STUBS/sacct.1" "$STUBS/sacct.db"
  out=$("$S" watch "$@" 2>"$SANDBOX/err") && rc=0 || rc=$?
  cut -f1,2 <<<"$out" | tr '\t\n' ' |'
  echo "$rc"
}

look 1 "100_0:101:RUNNING 100_1:100:PENDING" "100_0:101:RUNNING 100_[1]:100:PENDING"
look 2 "100_0:101:RUNNING 100_1:100:RUNNING" "100_0:101:RUNNING 100_1:100:RUNNING"
look 3 - "100_0:101:COMPLETED"
look 4 "" "100_0:101:COMPLETED 100_1:100:COMPLETED"
same "watch prints each task at the first look and then when its state changes, and ends when all have ended" \
  "100_0 RUNNING|100_1 PENDING|100_1 RUNNING|100_0 COMPLETED|100_1 COMPLETED|0" "$(watched 100)"
same "a look at which squeue fails is said and ends nothing" "slurmctl: squeue failed; queued jobs are missing" "$(grep '^slurmctl' "$SANDBOX/err")"
same "the record is that of list tasks" "$(echo 3 >"$STUBS/look"; "$S" list tasks 100 | tail -1)" "$(echo 0 >"$STUBS/look"; "$S" watch 100 2>/dev/null | tail -1)"
same "the job number of one task watches that task" "100_0 RUNNING|100_0 COMPLETED|0" "$(watched 101)"
same "ids come on stdin too" "100_0 RUNNING|100_0 COMPLETED|0" "$(printf '100_0\tRUNNING\n' | watched)"
same "without ids it does nothing" "|0" "$(watched </dev/null)"
SLURMCTL_CONFIG_DIR=$SANDBOX/always
mkdir -p "$SLURMCTL_CONFIG_DIR" && printf 'echo = "always"\n[watch]\nseconds = 0.01\n' >"$SLURMCTL_CONFIG_DIR/config.toml"
export SLURMCTL_CONFIG_DIR
watched 100_0 >/dev/null
same "the line of a look is printed once, and then the time between two looks" "# watch job 100_0|{ squeue|# look again every 0.01 s" \
  "$(sed -n 's/^  \({ squeue\) .*/\1/p; /^#/p' "$SANDBOX/err" | paste -sd'|')"
unset SLURMCTL_CONFIG_DIR

look 4 "" "100_0:101:COMPLETED 100_1:100:TIMEOUT"
same "a task that did not complete makes the exit status 1" "100_0 RUNNING|100_1 PENDING|100_1 RUNNING|100_0 COMPLETED|100_1 TIMEOUT|1" "$(watched 100)"
look 1 "" "200:200:COMPLETED"
same "a job that has ended is printed once" "200 COMPLETED|0" "$(watched 200)"
same "an id that nothing holds is named and fails, and the others are watched" "200 COMPLETED|1 slurmctl: watch: no job 999" \
  "$(watched 200 999) $(sed 's/;.*//' "$SANDBOX/err")"
same "watch of unknown ids alone ends at once" "|1" "$(watched 999)"
"$S" watch 12x 2>/dev/null && rc=0 || rc=$?
check "watch refuses what is not a job id" test "$rc" = 2
finish
