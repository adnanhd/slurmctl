#!/usr/bin/env bash
# Runs at once on one cache and logs folder end as the same runs one after another: no log lost, doubled or torn, no
# reader that fails or prints half a change, and a run that waits for another says so.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
OUT=$SANDBOX/runs WRAP=$SANDBOX/wrap
mkdir -p "$OUT" "$WRAP" "$XDG_CONFIG_HOME/slurmctl"
L=$XDG_STATE_HOME/slurmctl/logs CONF=$XDG_CONFIG_HOME/slurmctl/config.toml work=$(pwd -P)
export HELP_FILE=$ROOT/tests/sbatch-help.txt
printf 'ClusterName = truba\n' >"$STUBS/scontrol.out"
# sbatch gives each job an id of its own and, with QUEUE_DAY, queues it as submitted that day, logging where its
# --output says
cat >"$SANDBOX/bin/sbatch" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = --help ]; then cat "$HELP_FILE"; exit 0; fi
{ printf 'sbatch'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
exec 9>>"$STUBS/ids.lock"
flock 9
id=$(($(cat "$STUBS/ids" 2>/dev/null || echo 5000) + 1))
echo "$id" >"$STUBS/ids"
out=
for a; do case $a in --output=*) out=${a#--output=} ;; esac; done
[ -z "${QUEUE_DAY-}" ] || printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$id" "$id" "${QUEUE_DAY}T23:59:59" "$out" >>"$STUBS/squeue.db"
echo "$id"
EOF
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
chmod +x "$SANDBOX/bin/sbatch" "$WRAP"/*
export OUT PATH=$WRAP:$PATH
table "$STUBS/squeue.db" JobArrayID ArrayJobID JobID SubmitTime STDOUT
table "$STUBS/sacct.db" JobID JobIDRaw State End JobName WorkDir SubmitLine
# ended ID DAY: a job of this folder that ended on DAY, logging into the day folder of DAY
ended() { printf '%s\t%s\tCOMPLETED\t%sT10:00:00\tj\t%s\t%s\n' "$1" "$1" "$2" "$work" "sbatch --output=$L/$2/%j.out --error=$L/$2/%j.err --wrap=true" >>"$STUBS/sacct.db"; }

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

at_once submit 8 "$S" submit -- true
same "eight submits at once all exit 0" "$(zeros 8)" "$(rcs submit 8)"
same "each prints a job id of its own" "$(seq 5001 5008)" "$(cat "$OUT"/submit.*.out | sort -n)"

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

# pack logs: a month image that grows while runs read the logs it already holds and list the ones it takes in
printf '[pack]\noptions = "-no-progress -processors 1"\n' >"$CONF"
mkdir -p "$L/2026-01-05"
echo "out of 1001" >"$L/2026-01-05/1001.out"
ended 1001 2026-01-05
ended 1002 2026-01-06
SLURM_JOB_ID=9 "$S" pack logs 1001 >/dev/null 2>&1
mkdir -p "$L/2026-01-06"
head -c 30000000 /dev/urandom >"$L/2026-01-06/1002.out"
echo "err of 1002" >"$L/2026-01-06/1002.err"
read_image() {
  local out rc
  while [ ! -e "$OUT/image.packed" ]; do
    out=$("$S" cat 1001.out 2>&1) && rc=0 || rc=$?
    [ "$rc:$out" = "0:out of 1001" ] || echo "cat 1001.out: $rc ${out:0:100}"
    out=$("$S" list logs 1002 2>&1) && rc=0 || rc=$?
    [ "$rc:$(cut -f1 <<<"$out" | sort | paste -sd' ')" = "0:1002.err 1002.out" ] || echo "list logs 1002: $rc $(tr '\n\t' '| ' <<<"$out" | cut -c1-200)"
  done
}
image() {
  if [ "$RUN" = 1 ]; then SLURM_JOB_ID=9 "$S" pack logs 1002 >/dev/null 2>&1; echo "pack: $?"; : >"$OUT/image.packed"
  else read_image; fi
}
at_once image 8 image
same "a packer and seven readers at once: each read prints the log whole and each log once" "pack: 0" \
  "$(cat "$OUT"/image.*.out | sort | uniq -c | sed 's/^ *[0-9]* //')"
same "the image holds the logs it took in" "1001.out 1002.err 1002.out" \
  "$("$S" list logs | awk -F'\t' '$2 == "packed" { print $1 }' | sort | paste -sd' ')"
check "and no copy of it stays" test -z "$(find "$L" -maxdepth 1 -name '.*sqfs*')"
rm -f "$L"/2026-01.sqfs

# pack logs and submit: a day folder emptied by the packer stays while a job submitted into it waits, also when the
# packer's day and the queue's are already the next one
mkdir -p "$L/2026-03-31"
echo "out of 1101" >"$L/2026-03-31/1101.out"
ended 1101 2026-03-31
midnight() {
  if [ "$RUN" = 1 ]; then
    FAKE_DAY=2026-04-01 SLURM_JOB_ID=9 SLOW_mksquashfs=2 "$S" pack logs 1101 >/dev/null 2>"$OUT/midnight.packer.err"
    return
  fi
  while [ ! -e "$OUT/mksquashfs.started" ]; do sleep 0.01; done
  FAKE_DAY=2026-03-31 QUEUE_DAY=2026-04-01 "$S" submit -- true
}
rm -f "$OUT/mksquashfs.started"
at_once midnight 5 midnight
same "a packer and four submits into the day it empties all exit 0" "$(zeros 5)" "$(rcs midnight 5)"
check "the packer packed the ended job's log" test ! -e "$L/2026-03-31/1101.out"
check "the day folder of the queued jobs stays" test -d "$L/2026-03-31"
holding "$L/.days.lock"
err=$("$S" submit -- true 2>&1 >/dev/null)
wait "$HOLDER"
same "a submit that waits for the day folders says so" "slurmctl: waiting for $L" "$err"
rm "$CONF"

# pack logs, list logs and cat: readers of the day folders while a packer empties and removes them
table "$STUBS/squeue.db" JobArrayID ArrayJobID JobID SubmitTime STDOUT
for d in $(seq -w 1 24); do mkdir -p "$L/2026-02-$d" && echo "log $d" >"$L/2026-02-$d/12$d.out"; ended "12$d" "2026-02-$d"; done
want=$("$S" list logs | cut -f1 | sort)
days() {
  local out rc
  if [ "$RUN" = 1 ]; then SLURM_JOB_ID=9 SLOW_rm=0.02 SLOW_rmdir=0.02 "$S" pack logs $(seq 1201 1224) >/dev/null 2>&1; echo "pack: $?"; : >"$OUT/days.packed"; return; fi
  while [ ! -e "$OUT/days.packed" ]; do
    out=$("$S" list logs 2>&1) && rc=0 || rc=$?
    [ "$rc:$(cut -f1 <<<"$out" | sort)" = "0:$want" ] || echo "list logs: $rc $(cut -f1,2 <<<"$out" | tr '\n\t' '| ' | cut -c1-300)"
    out=$("$S" cat 1212.out 2>&1) && rc=0 || rc=$?
    [ "$rc:$out" = "0:log 12" ] || echo "cat 1212.out: $rc ${out:0:100}"
  done
}
at_once days 8 days
same "a packer and seven readers of its day folders: each lists every log once and prints it whole" "pack: 0" \
  "$(cat "$OUT"/days.*.out | sort | uniq -c | sed 's/^ *[0-9]* //')"
check "the emptied day folders are gone" test -z "$(find "$L" -maxdepth 1 -name '2026-02-*')"

# GPU samples: the tasks of an array append their samples at once, and a reader meets a sample half written
printf '[logs]\ngpu_seconds = "0.02"\n' >"$CONF"
"$S" submit --array=0-7 -- sleep 1 >/dev/null
job=$(cat "$STUBS/ids")
wrap=$(eval "args=($(grep '^sbatch' "$STUB_LOG" | tail -1 | sed 's/^sbatch //'))"; for a in "${args[@]}"; do [[ $a != --wrap=* ]] || printf '%s' "${a#--wrap=}"; done)
printf '#!/usr/bin/env bash\necho "0, 50, 1000, 81559"\necho "1, 50, 1000, 81559"\necho x >>"$OUT/smi.$SLURM_ARRAY_TASK_ID"\n' >"$WRAP/nvidia-smi"
printf '#!/usr/bin/env bash\necho n$SLURM_ARRAY_TASK_ID\n' >"$WRAP/hostname"
chmod +x "$WRAP/nvidia-smi" "$WRAP/hostname"
task() { SLURM_ARRAY_JOB_ID=$job SLURM_ARRAY_TASK_ID=$((RUN - 1)) sh -c "$wrap"; }
at_once gpu 8 task
same "eight tasks sampling at once all exit 0" "$(zeros 8)" "$(rcs gpu 8)"
samples=$(find "$L" -name "$job*.gpu.tsv" -exec cat {} +)
same "each sample line is whole" "" "$(awk -F'\t' 'NF != 7 || $7 != "81559"' <<<"$samples")"
same "and each task's samples are there" "$(seq 0 7)" "$(cut -f2 <<<"$samples" | sort -u)"
rm "$CONF"
day=$(date +%Y-%m-%d)
mkdir -p "$L/$day"
stub sacct
row() { local IFS=$'\t'; printf '%s\n' "$*"; }
row 7001 7001 COMPLETED 7724 16 1 07:36:47 110G "" "" "" "" "" "" cpu=16,gres/gpu=1,mem=110G,node=1 "$SANDBOX/work" >"$STUBS/sacct.out"
printf '%s\n' "100	-	n1	0	50	1000	81559" "130	-	n1	0	50	1000	81559" >"$L/$day/7001.gpu.tsv"
usage() { "$S" list usage 7001 | cut -f14; }
old=$(usage)
printf '160\t-\tn1\t0\t50\t2000' >>"$L/$day/7001.gpu.tsv"
at_once cut 8 usage
same "eight readers of a sample half written read the samples before it" "$(printf "$old%.0s\n" $(seq 8))" "$(cat "$OUT"/cut.*.out)"
printf '0\t81559\n' >>"$L/$day/7001.gpu.tsv"
same "and once it is whole, the sample with it" 20971520000 "$(usage)"
fake_sacct

# pipes: a list that holds the lock of the verb it feeds while it writes more than a pipe holds; the verb reads all
# its input before it takes the lock, so the pipe ends; timeout kills the pipe's own process group after 20 s
piped() { timeout 20 bash -c "$1" _ "$S" "$L" >/dev/null 2>&1; echo $?; }
mkdir -p "$L/2026-05-04"
for i in $(seq 1 1500); do : >"$L/2026-05-04/$((30000 + i)).out"; ended $((30000 + i)) 2026-05-04; done
same "list logs | pack logs ends while the list holds the lock of the day folders" 0 \
  "$(piped 'flock -s "$2/.days.lock" "$1" list logs --plain | SLURM_JOB_ID=9 "$1" pack logs')"
printf '5001\t5001\tFAILED\t2026-05-04T10:00:00\tj\t%s\tsbatch --wrap=true\n' "$work" >>"$STUBS/sacct.db"
same "resubmit ends while the list of its ids holds the lock of the day folders" 1 \
  "$(piped 'flock "$2/.days.lock" sh -c "echo 5001; seq -f x%g 50000" | "$1" resubmit')"
finish
