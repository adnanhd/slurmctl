#!/usr/bin/env bash
# submit, cancel, resubmit, list jobs and list tasks against stub Slurm commands.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
work=$(pwd -P)
L=$XDG_STATE_HOME/slurmctl/logs
today=$(date +%Y-%m-%d)
git init -q && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
head=$(git rev-parse HEAD)
printf '#!/bin/bash\n#SBATCH --array=0-3\n#SBATCH -J sweep  # the name\necho hi\n#SBATCH -o ignored.log\n' >run.slurm
printf '#!/bin/bash\n#SBATCH -o custom-%%j.log\necho hi\n' >custom.slurm
printf 'ClusterName = truba\n' >"$STUBS/scontrol.out"
echo 4242 >"$STUBS/sbatch.out"
last() { grep "^$1" "$STUB_LOG" | tail -1; }

id=$("$S" submit -p gpu run.slurm data.csv --time 1:00:00)
same "submit prints only the job id" 4242 "$id"
call=$(last sbatch)
check "options before and after the script go to the batch command" has "$call" "--partition=gpu --time=1:00:00 run.slurm data.csv"
check "an array job logs to the day folder by job and task" has "$call" "--output=$L/$today/%A_%a.out --error=$L/$today/%A_%a.err"
check "the day folder exists before the job starts" test -d "$L/$today"
rec=$(tail -1 "$XDG_STATE_HOME/slurmctl/.jobs.tsv")
same "submit records the job with its commit and words" \
  "4242	truba	$(cut -f3 <<<"$rec")	$work	$work	$head	$(git branch --show-current)		$L/$today/%A_%a.out	$L/$today/%A_%a.err	-p gpu run.slurm data.csv --time 1:00:00" "$rec"

echo 4243 >"$STUBS/sbatch.out"
"$S" submit --gres=gpu:1 -- python train.py --lr '0.1 x' >/dev/null
call=$(last sbatch)
check "-- CMD is the whole job, named for the command" has "$call" "--gres=gpu:1 --job-name=python --wrap=exec\\ python\\ train.py\\ --lr\\ \\'0.1\\ x\\'"
check "a single job logs to the day folder by job id" has "$call" "--output=$L/$today/%j.out"
same "the record keeps the words of -- CMD" "--gres=gpu:1 -- python train.py --lr '0.1 x'" "$(tail -1 "$XDG_STATE_HOME/slurmctl/.jobs.tsv" | cut -f11)"

echo 4244 >"$STUBS/sbatch.out"
"$S" submit custom.slurm >/dev/null
call=$(last sbatch)
check "a script that names its output gets no log options" test "$(grep -c -- --output= <<<"$call")" = 0
same "the record holds the script's output file" "$work/custom-%j.log	$work/custom-%j.log" "$(tail -1 "$XDG_STATE_HOME/slurmctl/.jobs.tsv" | cut -f9,10)"

# wrap_of: the job text of the last batch command
wrap_of() { local a; eval "args=($(last sbatch | sed 's/^sbatch //'))"; for a in "${args[@]}"; do [[ $a != --wrap=* ]] || printf '%s' "${a#--wrap=}"; done; }
echo 4246 >"$STUBS/sbatch.out"
same "submit reads command lines on stdin and prints the job id" 4246 \
  "$(printf '%s\n' 'X=1 ./bin/train --seed 1' '' 'X='\''a b'\''; echo "$X" "it'\''s"' | "$S" submit -p gpu)"
call=$(last sbatch)
check "several lines are one array named for the first command" has "$call" "--partition=gpu --job-name=train --array=0-1"
check "an array of lines logs by job and task" has "$call" "--output=$L/$today/%A_%a.out"
same "task i runs line i + 1" "a b it's" "$(SLURM_ARRAY_TASK_ID=1 sh -c "$(wrap_of)")"
SLURM_ARRAY_TASK_ID=2 sh -c "$(wrap_of)" && rc=0 || rc=$?
check "a task without a line fails" test "$rc" = 2
same "the record holds the lines as -- sh -c, which resubmit runs" "-p gpu --job-name=train --array=0-1 -- sh -c 'case" \
  "$(tail -1 "$XDG_STATE_HOME/slurmctl/.jobs.tsv" | cut -f11 | cut -c1-50)"
echo 4247 >"$STUBS/sbatch.out"
printf 'echo solo\n' | "$S" submit >/dev/null
check "one line is a job of its own" test "$(last sbatch | grep -c -- --array)" = 0
same "and runs that line" solo "$(sh -c "$(wrap_of)")"
n=$(grep -c '^sbatch' "$STUB_LOG")
out=$("$S" submit -p gpu </dev/null) && rc=0 || rc=$?
check "submit without a script, a command or lines submits nothing" test "$rc" = 0 -a -z "$out" -a "$(grep -c '^sbatch' "$STUB_LOG")" = "$n"
printf 'a\nb\n' | "$S" submit --array=0-3 2>/dev/null && rc=0 || rc=$?
check "the lines make the array; --array beside them is a usage error" test "$rc" = 2

"$S" submit --wrap="echo hi" --wait --no-requeue -J schlenk-pack >/dev/null
check "--wrap CMD of older callers still works" has "$(last sbatch)" "--wrap=echo\\ hi --wait --no-requeue --job-name=schlenk-pack"
"$S" submit run.slurm --after 77 >/dev/null
check "--after ID becomes an afterok dependency" has "$(last sbatch)" "--dependency=afterok:77 run.slurm"
"$S" submit -pgpu -vW -c4 run.slurm >/dev/null
check "short options join and take attached values" has "$(last sbatch)" "--partition=gpu --verbose --wait --cpus-per-task=4 run.slurm"
"$S" submit --part=gpu run.slurm >/dev/null
check "an unambiguous prefix of a long option is that option" has "$(last sbatch)" "--partition=gpu run.slurm"
"$S" submit -D /tmp --input in.txt run.slurm -- -x y >/dev/null
check "-- after the script passes the rest to the script" has "$(last sbatch)" "--chdir=/tmp --input=in.txt run.slurm -x y"

before=$(tree_sum "$XDG_STATE_HOME"; grep -c '^sbatch' "$STUB_LOG")
dry=$("$S" submit --dry-run -p gpu run.slurm)
check "submit --dry-run prints the batch command" has "$dry" "sbatch --parsable --output="
dry2=$("$S" -n submit -p gpu run.slurm)
same "the global -n is the same dry run" "$dry" "$dry2"
same "a dry run submits and records nothing" "$before" "$(tree_sum "$XDG_STATE_HOME"; grep -c '^sbatch' "$STUB_LOG")"
"$S" submit nosuch.slurm 2>/dev/null && rc=0 || rc=$?
check "a missing script is an error" test "$rc" = 1
"$S" submit -p gpu -- 2>/dev/null && rc=0 || rc=$?
check "-- without a command is a usage error" test "$rc" = 2
n=$(wc -l <"$XDG_STATE_HOME/slurmctl/.jobs.tsv")
: >"$STUBS/sbatch.out"
echo 1 >"$STUBS/sbatch.rc"
"$S" submit run.slurm 2>/dev/null && rc=0 || rc=$?
check "a failed submission keeps the batch command's status and records nothing" test "$rc" = 1 -a "$(wc -l <"$XDG_STATE_HOME/slurmctl/.jobs.tsv")" = "$n"
echo 4250 >"$STUBS/sbatch.out"
echo 3 >"$STUBS/sbatch.rc"
out=$("$S" submit --wait run.slurm) && rc=0 || rc=$?
check "a job that --wait sees fail is recorded and its status kept" test "$rc" = 3 -a "$out" = 4250
rm "$STUBS/sbatch.rc"

# the words of -- CMD reach the job unchanged
SLURMCTL_HOME=$ROOT
. "$ROOT/lib/core.sh"
bad=0
for i in $(seq 1 40); do
  words=("a b" "'" '"' '$x' '\' "$(head -c 12 /dev/urandom | LC_ALL=C tr -dc 'a-z \047"$\\&;|*?~')" "-$i" "")
  eval "back=($(shq "${words[@]}"))"
  [ "${#back[@]}" = "${#words[@]}" ] || bad=1
  for j in "${!words[@]}"; do [ "${back[j]}" = "${words[j]}" ] || bad=1; done
done
check "40 random word lists survive shq and eval" test "$bad" = 0

# queue and accounting: an array 4242 with a task per state, a cancelled job 4300 and a job 5000 of another folder
printf '%s\n' "4242_2	RUNNING	gpu	sweep	${today}T10:00:00	${today}T10:05:00	1:00	node1	None	-	$work	$work/run.slurm	-" \
  "4242_3	PENDING	gpu	sweep	${today}T10:00:00	${today}T12:00:00	0:00		Priority	-	$work	$work/run.slurm	-" \
  "5000_N/A	PENDING	cpu	other	${today}T09:00:00	N/A	0:00		Resources	-	/elsewhere	/elsewhere/x.sh	-" >"$STUBS/squeue.out"
cat >"$SANDBOX/bin/squeue" <<'EOF'
#!/usr/bin/env bash
{ printf 'squeue'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in *" %i %F "*) printf '%s\n' '4242_2 4242' '4242_3 4242' '5000 5000' '1001 1001' '1002_3 1002' ;; *) cat "$STUBS/squeue.out" ;; esac
EOF
chmod +x "$SANDBOX/bin/squeue"
printf '%s\n' "4242_0	COMPLETED	gpu	sweep	${today}T10:00:00	${today}T10:01:00	00:04:00	node2	None	0:0	$work	sbatch run.slurm	${today}T10:05:00" \
  "4242_1	FAILED	gpu	sweep	${today}T10:00:00	${today}T10:01:00	00:02:00	node3	None	1:0	$work	sbatch run.slurm	${today}T10:03:00" \
  "4242_2	RUNNING	gpu	sweep	${today}T10:00:00	${today}T10:05:00	00:01:00	node1	None	0:0	$work	sbatch run.slurm	Unknown" \
  "4242_[3]	PENDING	gpu	sweep	${today}T10:00:00	Unknown	00:00:00	None assigned	Priority	0:0	$work	sbatch run.slurm	Unknown" \
  "4300	CANCELLED by 1	cpu	single	${today}T08:00:00	${today}T08:00:00	00:00:00	None assigned	None	0:0	$work	sbatch x.sh	${today}T08:00:00" >"$STUBS/sacct.tab"
printf '%s\n' '4242_0|COMPLETED' '4242_1|FAILED' '4242_2|RUNNING' '4242_[3]|PENDING' >"$STUBS/sacct.pipe"
cat >"$SANDBOX/bin/sacct" <<'EOF'
#!/usr/bin/env bash
{ printf 'sacct'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in *" --delimiter="*) cat "$STUBS/sacct.tab" ;; *) cat "$STUBS/sacct.pipe" ;; esac
EOF
chmod +x "$SANDBOX/bin/sacct"

jobs=$("$S" list jobs)
same "list jobs prints the jobs of this folder" "4242 4243 4300" "$(cut -f1 <<<"$jobs" | grep -v '^424[4-9]\|^4250' | tr '\n' ' ' | sed 's/ $//')"
same "an array job sums its tasks: completed/running/pending/failed/total" \
  "4242	RUNNING	1/1/1/1/4	sweep	gpu	$(cut -f3 <<<"$rec")	$today 10:01	00:04:00	node1	-	${head:0:10}	-p gpu run.slurm data.csv --time 1:00:00" \
  "$(grep '^4242	' <<<"$jobs")"
same "a cancelled job keeps its state" "CANCELLED" "$(grep '^4300	' <<<"$jobs" | cut -f2)"
all=$("$S" list jobs --all)
same "list jobs --all adds the jobs of other folders, unknown start as -" "5000	PENDING	-	other	cpu	$today 09:00	-" \
  "$(grep '^5000	' <<<"$all" | cut -f1-7)"
same "list jobs --state pending keeps pending jobs" "5000" "$("$S" list jobs --all --state pending | cut -f1)"
tasks=$("$S" list tasks 4242)
same "list tasks prints each task once" "4242_0 COMPLETED|4242_1 FAILED|4242_2 RUNNING|4242_3 PENDING" \
  "$(cut -f1,2 <<<"$tasks" | tr '\t\n' ' |' | sed 's/|$//')"
same "a pending task shows its expected start" "$today 12:00" "$(grep '^4242_3' <<<"$tasks" | cut -f3)"
same "list tasks ID_TASK keeps that task" "4242_1	FAILED	$today 10:01	00:02:00	node3	-	1:0	$today 10:03" "$("$S" list tasks 4242_1)"
same "an ended task shows its end, a running or pending one -" "$today 10:05|-|-" \
  "$(grep -e '^4242_0' -e '^4242_2' -e '^4242_3' <<<"$tasks" | cut -f8 | paste -sd'|')"

before=$(tree_sum "$XDG_STATE_HOME")
picked=$("$S" list tasks --state pending 4242)
same "list tasks | cancel -n acts on the ids list tasks prints" "$(cut -f1 <<<"$picked")" "$(printf '%s\n' "$picked" | "$S" cancel -n)"
check "cancel -n calls no scancel" not_called scancel
same "cancel -n writes nothing" "$before" "$(tree_sum "$XDG_STATE_HOME")"
same "list tasks | cancel cancels those ids" "4242_3" "$(printf '%s\n' "$picked" | "$S" cancel)"
check "cancel passes the ids to scancel" has "$(last scancel)" "scancel 4242_3"
"$S" cancel 1001 1002_3 >/dev/null
check "cancel takes ids as arguments" has "$(last scancel)" "scancel 1001 1002_3"
n=$(grep -c '^scancel' "$STUB_LOG")
"$S" cancel </dev/null >/dev/null
same "cancel without ids cancels nothing" "$n" "$(grep -c '^scancel' "$STUB_LOG")"
"$S" cancel 12x 2>/dev/null && rc=0 || rc=$?
check "cancel refuses what is not a job id" test "$rc" = 2

echo 4260 >"$STUBS/sbatch.out"
before=$(tree_sum "$XDG_STATE_HOME"; grep -c '^sbatch' "$STUB_LOG")
dry=$("$S" resubmit -n 4242 2>/dev/null)
check "resubmit -n prints the batch command with the failed tasks" has "$dry" "--array=1 run.slurm data.csv"
same "resubmit -n submits and writes nothing" "$before" "$(tree_sum "$XDG_STATE_HOME"; grep -c '^sbatch' "$STUB_LOG")"
same "resubmit prints the new job id" 4260 "$("$S" resubmit 4242 2>/dev/null)"
check "resubmit runs the recorded words with the failed tasks last" has "$(last sbatch)" "--partition=gpu --time=1:00:00 --array=1 run.slurm data.csv"
same "the resubmitted job is recorded with its array" "--partition=gpu --time=1:00:00 --array=1 run.slurm -- data.csv" "$(tail -1 "$XDG_STATE_HOME/slurmctl/.jobs.tsv" | cut -f11)"
"$S" resubmit 4300 2>/dev/null && rc=0 || rc=$?
check "resubmit of a job the record file lacks fails" test "$rc" = 1
same "list jobs | resubmit reads the ids on stdin" 4260 "$("$S" list jobs 4242 | "$S" resubmit 2>/dev/null)"

# job ids that read as one number are two ids
printf '%s\n' "12345678901234567890	COMPLETED	cpu	long	${today}T08:00:00	${today}T08:00:00	00:00:00	None assigned	None	0:0	$work	sbatch x.sh	${today}T08:00:00" >>"$STUBS/sacct.tab"
for twin in 4242:04242 4242:04242_1 12345678901234567890:12345678901234567891; do
  one=${twin%%:*} two=${twin#*:}
  err=$("$S" list jobs "$one" "$two" 2>&1 >/dev/null) && rc=0 || rc=$?
  check "list jobs $one $two finds no job $two" test "$rc" = 1 -a "$(grep -c "no job $two;" <<<"$err")" = 1
done
"$S" resubmit -n 04242 >/dev/null 2>&1 && rc=0 || rc=$?
check "resubmit 04242 finds no record of job 4242" test "$rc" = 1

# a project whose path holds \t or \\ lists the job recorded there and the one queued there
cat >"$SANDBOX/bin/squeue" <<'EOF'
#!/usr/bin/env bash
case " $* " in *"%F	%Z"*) cat "$STUBS/squeue.fz" ;; *" %i %F "*) ;; *) cat "$STUBS/squeue.out" ;; esac
EOF
cat >"$SANDBOX/bin/scontrol" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in "show job") echo "JobId=${*: -1} JobName=x" ;; *) echo 'ClusterName = truba' ;; esac
EOF
: >"$STUBS/sacct.tab"
n=6000
for dir in 'p\tq' 'p\\q'; do
  mkdir "$SANDBOX/$dir" && cd "$SANDBOX/$dir"
  echo $n >"$STUBS/sbatch.out"
  "$S" submit -- true >/dev/null
  printf '%s\n' "$((n + 1))	PENDING	cpu	q	${today}T09:00:00	N/A	0:00		Priority	-	$(pwd -P)	x.sh	-" >"$STUBS/squeue.out"
  printf '%s\t%s\n' $n /elsewhere $((n + 1)) "$(pwd -P)" >"$STUBS/squeue.fz"
  same "list jobs in $dir lists the job recorded there and the one queued there" "$n $((n + 1))" \
    "$("$S" list jobs | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
  same "list settings in $dir reads the same jobs" "$n $((n + 1))" \
    "$("$S" list settings | cut -f1 | sort -u | tr '\n' ' ' | sed 's/ $//')"
  cd "$work"
  n=$((n + 10))
done
finish
