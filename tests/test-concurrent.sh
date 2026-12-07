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

# pack logs: a month image that grows while runs read the logs it already holds and list the ones it takes in
printf '[pack]\noptions = "-no-progress -processors 1"\n' >"$CONF"
mkdir -p "$L/2026-01-05"
echo "out of 1001" >"$L/2026-01-05/1001.out"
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
: >"$STUBS/queue"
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
: >"$STUBS/queue"
for d in $(seq -w 1 24); do mkdir -p "$L/2026-02-$d" && echo "log $d" >"$L/2026-02-$d/12$d.out"; done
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

# list leftovers, list history and remove leftovers: removals of one set of files at once, and walks over them
mkdir -p "$HOME/.slurm/log"
for i in $(seq 1 200); do : >"$HOME/.slurm/log/$i.out"; done
for i in $(seq 1 20); do printf '{"job_id":"%s","script":"wrap","created":"2026-03-01T09:00:00+03:00"}\n' $((8000 + i)) >"$HOME/.slurm/log/-p$i.slurm.log"; done
"$S" list history | "$S" add jobs >/dev/null
"$S" list leftovers >"$OUT/leftovers"
gone() {
  local out rc
  if [ "$RUN" -le 4 ]; then "$S" remove leftovers <"$OUT/leftovers" 2>/dev/null; : >"$OUT/gone.done.$RUN"; return; fi
  while [ "$(ls "$OUT"/gone.done.* 2>/dev/null | wc -l)" -lt 4 ]; do
    out=$("$S" list leftovers 2>&1) && rc=0 || rc=$?
    [ "$rc" = 0 ] && ! grep -vxFf "$OUT/leftovers" <<<"$out" | grep -q . || echo "list leftovers: $rc ${out:0:200}" >&2
    out=$("$S" list history 2>&1) && rc=0 || rc=$?
    [ "$rc" = 0 ] && ! grep -v '^80[0-2][0-9]	truba	2026-03-01 09:00	' <<<"$out" | grep -q . || echo "list history: $rc ${out:0:200}" >&2
  done
}
at_once gone 8 gone
same "four removals at once report each file once, as one after another would" "$(cut -f1,2 "$OUT/leftovers" | sort)" \
  "$(cat "$OUT"/gone.[1-4].out | sort)"
same "and remove every file" "" "$(find "$HOME/.slurm" -type f)"
same "readers of the files they remove exit 0 and print only files there were" "" "$(cat "$OUT"/gone.[5-8].err)"

# pipes: a list that holds the lock of the verb it feeds, shared, while it writes more than a pipe holds; the verb reads
# all its input before it takes the lock, so the pipe ends; timeout kills the pipe's own process group after 20 s
piped() { timeout 20 bash -c "$1" _ "$S" "$JOBS" "$L" >/dev/null 2>&1; echo $?; }
for i in $(seq 1 5000); do printf '{"job_id":"%s","script":"wrap","created":"2026-03-02T09:00:00+03:00"}\n' $((20000 + i)); done >"$HOME/.slurm/log/-big.slurm.log"
same "list history | add jobs ends while the list holds the record lock" 0 \
  "$(piped 'flock -s "$2.lock" "$1" list history | "$1" add jobs')"
mkdir -p "$L/2026-05-04"
for i in $(seq 1 1500); do : >"$L/2026-05-04/$((30000 + i)).out"; done
same "list logs | pack logs ends while the list holds the lock of the day folders" 0 \
  "$(piped 'flock -s "$3/.days.lock" "$1" list logs --plain | SLURM_JOB_ID=9 "$1" pack logs')"
printf '5001|FAILED\n' >"$STUBS/sacct.out"
same "resubmit ends while the list of its ids holds the record lock" 1 \
  "$(piped 'flock -s "$2.lock" sh -c "echo 5001; seq -f x%g 50000" | "$1" resubmit')"
finish
