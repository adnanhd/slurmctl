#!/usr/bin/env bash
# Runs at once on one record file, cache and logs folder end as the same runs one after another: no record lost,
# doubled or torn, no reader that fails or prints half a change, and a run that waits for another says so.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
OUT=$SANDBOX/runs WRAP=$SANDBOX/wrap
mkdir -p "$OUT" "$WRAP" "$XDG_CONFIG_HOME/slurmctl"
JOBS=$XDG_STATE_HOME/slurmctl/.jobs.tsv L=$XDG_STATE_HOME/slurmctl/logs CONF=$XDG_CONFIG_HOME/slurmctl/config.toml
export HELP_FILE=$ROOT/tests/sbatch-help.txt
printf 'ClusterName = truba\n' >"$STUBS/scontrol.out"
# sbatch gives each job an id of its own and, with QUEUE_DAY, queues it as submitted that day
cat >"$SANDBOX/bin/sbatch" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = --help ]; then cat "$HELP_FILE"; exit 0; fi
{ printf 'sbatch'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
exec 9>>"$STUBS/ids.lock"
flock 9
id=$(($(cat "$STUBS/ids" 2>/dev/null || echo 5000) + 1))
echo "$id" >"$STUBS/ids"
[ -z "${QUEUE_DAY-}" ] || echo "$id ${QUEUE_DAY}T23:59:59" >>"$STUBS/queue"
echo "$id"
EOF
printf '#!/usr/bin/env bash\n[ ! -f "$STUBS/queue" ] || cat "$STUBS/queue"\n' >"$SANDBOX/bin/squeue"
# date answers for the day FAKE_DAY when it is set and the caller names no date of its own
cat >"$WRAP/date" <<EOF
#!/usr/bin/env bash
case " \$* " in *" -d "*) exec $(command -v date) "\$@" ;; esac
[ -z "\${FAKE_DAY-}" ] || exec $(command -v date) -d "\$FAKE_DAY \$($(command -v date) +%H:%M:%S)" "\$@"
exec $(command -v date) "\$@"
EOF
# mksquashfs, rm, rmdir and sort take SLOW_<name> seconds longer when it is set, so that other runs meet each step of a
# run
for c in mksquashfs rm rmdir sort; do
  printf '#!/usr/bin/env bash\n[ -z "${SLOW_%s-}" ] || { : >"$OUT/%s.started"; sleep "$SLOW_%s"; }\nexec %s "$@"\n' \
    "$c" "$c" "$c" "$(command -v "$c")" >"$WRAP/$c"
done
chmod +x "$SANDBOX/bin/sbatch" "$SANDBOX/bin/squeue" "$WRAP"/*
export OUT PATH=$WRAP:$PATH

# at_once NAME N COMMAND...: N runs of COMMAND started together; run i, with RUN=i, leaves $OUT/NAME.i.out, .err
# and .rc
at_once() {
  local name=$1 n=$2 i
  local -a pids=()
  shift 2
  rm -f "$OUT/$name.go"
  for ((i = 1; i <= n; i++)); do
    (
      while [ ! -e "$OUT/$name.go" ]; do sleep 0.01; done
      RUN=$i "$@" >"$OUT/$name.$i.out" 2>"$OUT/$name.$i.err"
      echo $? >"$OUT/$name.$i.rc"
    ) &
    pids+=($!)
  done
  : >"$OUT/$name.go"
  wait "${pids[@]}"
}
# rcs NAME N: the exit status of each run
rcs() { local i; for ((i = 1; i <= $2; i++)); do printf '%s ' "$(cat "$OUT/$1.$i.rc")"; done | sed 's/ $//'; }
zeros() { printf '0%.0s ' $(seq "$1") | sed 's/ $//'; }
# holding LOCK: take LOCK in a process of its own for a second, and return once it holds it
holding() {
  rm -f "$OUT/held"
  flock "$1" bash -c ': >"$OUT/held"; sleep 1' &
  HOLDER=$!
  while [ ! -e "$OUT/held" ]; do sleep 0.01; done
}
# rec ID...: a job record of each id
rec() { local id; for id; do printf '%s\ttruba\t2026-12-01 10:00\t/p\t/p\t\t\t\t-\t-\t-\n' "$id"; done; }

# add jobs and submit: the record file
add() { { rec 901 902 903; rec $((910 + RUN)); } | SLOW_sort=0.3 "$S" add jobs; }
at_once add 8 add
same "eight add jobs at once all exit 0" "$(zeros 8)" "$(rcs add 8)"
same "the record file holds each record once" "$(rec 901 902 903 911 912 913 914 915 916 917 918)" "$(tail -n +2 "$JOBS")"
same "each record is printed by the one run that added it" "$(rec 901 902 903 911 912 913 914 915 916 917 918)" \
  "$(cat "$OUT"/add.*.out | sort -n)"
holding "$JOBS.lock"
err=$(rec 920 | "$S" add jobs 2>&1 >/dev/null)
wait "$HOLDER"
same "a run that waits for the record file says so" "slurmctl: waiting for $JOBS" "$err"
check "and then adds its record" grep -q '^920	' "$JOBS"
at_once submit 8 "$S" submit -- true
same "eight submits at once all exit 0" "$(zeros 8)" "$(rcs submit 8)"
same "each prints a job id of its own" "$(seq 5001 5008)" "$(cat "$OUT"/submit.*.out | sort -n)"
same "the record file holds the eight jobs" "$(seq 5001 5008)" "$(tail -n +2 "$JOBS" | cut -f1 | grep '^50')"

# options.tsv: submits that rewrite it with another table while runs check a setting of submit.values against it
printf '[submit.values]\npartition = "partitions"\n' >"$CONF"
for v in a b; do
  awk -v v=$v 'BEGIN { for (i = 1; i <= 30000; i++) printf "      --%s%05d=X               filler\n", v, i
                       print "  -p, --partition=PART       partition" }' >"$STUBS/help-$v.txt"
done
options() {
  local k v
  if [ "$RUN" -le 3 ]; then
    for k in 1 2 3 4 5 6; do
      v=a
      [ $(((k + RUN) % 2)) = 0 ] || v=b
      HELP_FILE=$STUBS/help-$v.txt "$S" submit -- true >/dev/null 2>&1 || echo "submit: $?"
    done
    : >"$OUT/options.done.$RUN"
    return
  fi
  while [ ! -e "$OUT/options.done.1" ] || [ ! -e "$OUT/options.done.2" ] || [ ! -e "$OUT/options.done.3" ]; do
    "$S" list config >/dev/null 2>"$OUT/options.err.$RUN" || echo "list config: $? $(cat "$OUT/options.err.$RUN")"
  done
}
at_once options 8 options
same "submits that rewrite options.tsv while five runs read it: every run exits 0" "" "$(cat "$OUT"/options.*.out | sort | uniq -c)"
same "options.tsv holds one of the tables whole" 1 "$(grep -c -- '^--partition	' "$XDG_CACHE_HOME/slurmctl/options.tsv")"
rm "$CONF"

finish
