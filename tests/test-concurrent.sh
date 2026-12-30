#!/usr/bin/env bash
# Runs at once on one cache and logs folder end as the same runs one after another: no reader that fails or prints half a
# change, and no sample torn.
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
# sbatch gives each job an id of its own
cat >"$SANDBOX/bin/sbatch" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = --help ]; then cat "$HELP_FILE"; exit 0; fi
{ printf 'sbatch'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
exec 9>>"$STUBS/ids.lock"
flock 9
id=$(($(cat "$STUBS/ids" 2>/dev/null || echo 5000) + 1))
echo "$id" >"$STUBS/ids"
echo "$id"
EOF
chmod +x "$SANDBOX/bin/sbatch"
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

# GPU samples: the tasks of an array append their samples at once, and a reader meets a sample half written
printf '[logs]\ngpu_seconds = "0.02"\n' >"$CONF"
"$S" submit --array=0-7 -- sleep 1 >/dev/null
job=$(cat "$STUBS/ids")
wrap=$(eval "args=($(grep '^sbatch' "$STUB_LOG" | tail -1 | sed 's/^sbatch //'))"; for a in "${args[@]}"; do [[ $a != --wrap=* ]] || printf '%s' "${a#--wrap=}"; done)
printf '#!/usr/bin/env bash\necho "0, 50, 1000, 81559"\necho "1, 50, 1000, 81559"\necho x >>"$OUT/smi.$SLURM_ARRAY_TASK_ID"\n' >"$WRAP/nvidia-smi"
printf '#!/usr/bin/env bash\necho n$SLURM_ARRAY_TASK_ID\n' >"$WRAP/hostname"
chmod +x "$WRAP/nvidia-smi" "$WRAP/hostname"
task() { SLURM_JOB_GPUS=0,1 SLURM_ARRAY_JOB_ID=$job SLURM_ARRAY_TASK_ID=$((RUN - 1)) sh -c "$wrap"; }
at_once gpu 8 task
same "eight tasks sampling at once all exit 0" "$(zeros 8)" "$(rcs gpu 8)"
samples=$(find "$L" -name "$job*.gpu.tsv" -exec cat {} +)
same "each sample line is whole" "" "$(awk -F'\t' 'NF != 7 || $7 != "81559"' <<<"$samples")"
same "and each task's samples are there" "$(seq 0 7)" "$(cut -f2 <<<"$samples" | sort -u)"
( unset SLURM_JOB_GPUS; SLURM_ARRAY_JOB_ID=77 SLURM_ARRAY_TASK_ID=0 sh -c "$wrap" )
check "a job without a GPU writes no sample" test -z "$(find "$L" -name '77_*.gpu.tsv')"
# the sampler outlives neither the command of its job nor a job without a GPU
printf '[logs]\ngpu_seconds = "0.3"\n' >"$CONF"
"$S" submit -- sh -c 'pgrep -P $$ -f "[s]ampler.sh" | wc -l; exit 3' >/dev/null
wrap=$(eval "args=($(grep '^sbatch' "$STUB_LOG" | tail -1 | sed 's/^sbatch //'))"; for a in "${args[@]}"; do [[ $a != --wrap=* ]] || printf '%s' "${a#--wrap=}"; done)
out=$(SLURM_JOB_GPUS=0 SLURM_JOB_ID=78 sh -c "$wrap") && rc=0 || rc=$?
same "the job is its command, with a sampler beside it, and ends with its status" "1 3" "$out $rc"
sleep 0.7
check "no sampler goes on after the command has ended" test -z "$(pgrep -f "sampler.sh $L")"
rm "$CONF"
day=$(date +%Y-%m-%d)
mkdir -p "$L/$day"
stub sacct
row() { local f out=; for f; do out+=@@$f; done; printf '%s\n' "${out#@@}"; }
row 7001 7001 COMPLETED 7724 16 1 07:36:47 110G "" "" "" "" "" "" cpu=16,gres/gpu=1,mem=110G,node=1 "$SANDBOX/work" >"$STUBS/sacct.out"
printf '%s\n' "100	-	n1	0	50	1000	81559" "130	-	n1	0	50	1000	81559" >"$L/$day/7001.gpu.tsv"
usage() { "$S" list usage 7001 | cut -f14; }
old=$(usage)
printf '160\t-\tn1\t0\t50\t2000' >>"$L/$day/7001.gpu.tsv"
at_once cut 8 usage
same "eight readers of a sample half written read the samples before it" "$(printf "$old%.0s\n" $(seq 8))" "$(cat "$OUT"/cut.*.out)"
printf '0\t81559\n' >>"$L/$day/7001.gpu.tsv"
same "and once it is whole, the sample with it" 20971520000 "$(usage)"
finish
