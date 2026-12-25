#!/usr/bin/env bash
# submit, cancel, resubmit, list jobs and list tasks against stub Slurm commands, accounting and the queue as the
# tables of fake_sacct and fake_squeue hold them.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
L=$XDG_STATE_HOME/slurmctl/logs
today=$(date +%Y-%m-%d)
git init -q && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git remote add origin git@host:a/b.git
head=$(git rev-parse HEAD) branch=$(git branch --show-current)
prov="commit=$head,branch=$branch,remote=git@host:a/b.git,project=$work"
printf '#!/bin/bash\n#SBATCH --array=0-3\n#SBATCH -J sweep  # the name\necho hi\n#SBATCH -o ignored.log\n' >run.slurm
printf '#!/bin/bash\n#SBATCH -o custom-%%j.log\necho hi\n' >custom.slurm
printf '#!/bin/bash\n#SBATCH --comment=row=s1\necho hi\n' >commented.slurm
printf 'ClusterName = truba\n' >"$STUBS/scontrol.out"
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[logs]\ngpu_seconds = ""\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
table "$STUBS/sacct.db" JobID JobIDRaw State Partition JobName Submit Start End Elapsed NodeList Reason ExitCode WorkDir \
  Comment SubmitLine
table "$STUBS/squeue.db" JobArrayID ArrayJobID ArrayTaskID JobID State Partition Name SubmitTime StartTime TimeUsed \
  NodeList Reason WorkDir Command Comment CPUs QOS TimeLimit
echo 4242 >"$STUBS/sbatch.out"
last() { grep "^$1" "$STUB_LOG" | tail -1; }
# line_of CALL: a logged call as Slurm keeps its submit line, its words joined by spaces
line_of() { local -a w; eval "w=($1)"; local IFS=' '; printf '%s' "${w[*]}"; }
# word_of CALL OPTION: the value of --OPTION=VALUE in a logged call
word_of() { local -a w; local a; eval "w=($1)"; for a in "${w[@]}"; do [[ $a != "--$2="* ]] || printf '%s' "${a#*=}"; done; }
# acct ID STATE DIR COMMENT LINE: a job of accounting that ended today, its fields separated by tabs, LINE last
acct() {
  printf '%s\t' "$1" "$1" "$2" cpu x "${today}T09:00:00" "${today}T09:00:00" "${today}T09:01:00" 00:01:00 node1 None 0:0 \
    "$3" "$4" >>"$STUBS/sacct.db"
  printf '%s\n' "${5//$'\n'/$'\036'}" >>"$STUBS/sacct.db"
}

id=$("$S" submit -p gpu run.slurm data.csv --time 1:00:00)
same "submit prints only the job id" 4242 "$id"
call=$(last sbatch)
check "options before and after the script go to the batch command" has "$call" "--partition=gpu --time=1:00:00 run.slurm data.csv"
check "an array job logs to the day folder by job and task" has "$call" "--output=$L/$today/%A_%a.out --error=$L/$today/%A_%a.err"
check "the day folder exists before the job starts" test -d "$L/$today"
same "the comment holds the commit, branch, remote and project" "$prov" "$(word_of "$call" comment)"
same "submit writes no file but the day folder" "" "$(find "$XDG_STATE_HOME" "$XDG_DATA_HOME" -type f ! -path "$L/*")"
line4242=$(line_of "$call")

echo 4243 >"$STUBS/sbatch.out"
"$S" submit --gres=gpu:1 -- python train.py --lr '0.1 x' >/dev/null
call=$(last sbatch)
check "-- CMD is the whole job, named for the command" has "$call" "--gres=gpu:1 --job-name=python --wrap=exec\\ python\\ train.py\\ --lr\\ \\'0.1\\ x\\'"
check "a single job logs to the day folder by job id" has "$call" "--output=$L/$today/%j.out"
"$S" submit -- './my tool' x >/dev/null
same "a blank in the command's name is _ in the job's" "my_tool" "$(word_of "$(last sbatch)" job-name)"

echo 4244 >"$STUBS/sbatch.out"
"$S" submit custom.slurm >/dev/null
call=$(last sbatch)
check "a script that names its output gets no log options" test "$(grep -c -- --output= <<<"$call")" = 0

"$S" submit --comment='row=r1,run=u 2' -- true >/dev/null
same "the user's comment items follow, a blank as %20" "$prov,row=r1,run=u%202" "$(word_of "$(last sbatch)" comment)"
"$S" submit --comment=commit=abc -- true >/dev/null
same "an item the user gives replaces the one submit writes" "branch=$branch,remote=git@host:a/b.git,project=$work,commit=abc" \
  "$(word_of "$(last sbatch)" comment)"
"$S" submit commented.slurm >/dev/null
same "the comment of the script follows the provenance" "$prov,row=s1" "$(word_of "$(last sbatch)" comment)"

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
lines_call=$call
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
check "--wrap CMD of older callers still works, the job text last" has "$(last sbatch)" "--wait --no-requeue --job-name=schlenk-pack --wrap=echo\\ hi"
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
check "submit --dry-run prints the batch command" has "$dry" "sbatch --parsable --comment=$prov --output="
dry2=$("$S" -n submit -p gpu run.slurm)
same "the global -n is the same dry run" "$dry" "$dry2"
same "a dry run submits and writes nothing" "$before" "$(tree_sum "$XDG_STATE_HOME"; grep -c '^sbatch' "$STUB_LOG")"
"$S" submit nosuch.slurm 2>/dev/null && rc=0 || rc=$?
check "a missing script is an error" test "$rc" = 1
"$S" submit -p gpu -- 2>/dev/null && rc=0 || rc=$?
check "-- without a command is a usage error" test "$rc" = 2
: >"$STUBS/sbatch.out"
echo 1 >"$STUBS/sbatch.rc"
out=$("$S" submit run.slurm 2>/dev/null) && rc=0 || rc=$?
check "a failed submission keeps the batch command's status and prints no id" test "$rc" = 1 -a -z "$out"
echo 4250 >"$STUBS/sbatch.out"
echo 3 >"$STUBS/sbatch.rc"
out=$("$S" submit --wait run.slurm) && rc=0 || rc=$?
check "a job that --wait sees fail prints its id and keeps its status" test "$rc" = 3 -a "$out" = 4250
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

# the queue: tasks 2 and 3 of the array 4242 and a job 5000 of another folder; accounting: the array 4242, which
# submit sent, with a task per state, keeping no comment, as Slurm without job_comment keeps none; a cancelled job;
# and three jobs sent with the batch command itself: 4310 from this folder, its comment in its submit line, 4311 from
# another folder that its comment names as its project, kept in the comment field, and 4312 of another project
rows "$STUBS/squeue.db" \
  "4242_2|4242|2|42422|RUNNING|gpu|sweep|${today}T10:00:00|${today}T10:05:00|1:00|node1|None|$work|$work/run.slurm||16|long|6:00:00" \
  "4242_3|4242|3|4242|PENDING|gpu|sweep|${today}T10:00:00|${today}T12:00:00|0:00||Priority|$work|$work/run.slurm||16|long|3-00:00:00" \
  "5000|5000||5000|PENDING|cpu|other|${today}T09:00:00|N/A|0:00||Resources|/elsewhere|/elsewhere/x.sh|"
rows "$STUBS/sacct.db" \
  "4242_0|42420|COMPLETED|gpu|sweep|${today}T10:00:00|${today}T10:01:00|${today}T10:05:00|00:04:00|node2|None|0:0|$work||$line4242" \
  "4242_1|42421|FAILED|gpu|sweep|${today}T10:00:00|${today}T10:01:00|${today}T10:03:00|00:02:00|node3|None|1:0|$work||$line4242" \
  "4242_2|42422|RUNNING|gpu|sweep|${today}T10:00:00|${today}T10:05:00|Unknown|00:01:00|node1|None|0:0|$work||$line4242" \
  "4242_[3]|4242|PENDING|gpu|sweep|${today}T10:00:00|Unknown|Unknown|00:00:00|None assigned|Priority|0:0|$work||$line4242" \
  "4300|4300|CANCELLED by 1|cpu|single|${today}T08:00:00|${today}T08:00:00|${today}T08:00:00|00:00:00|None assigned|None|0:0|$work||sbatch x.sh" \
  "4310|4310|COMPLETED|cpu|raw|${today}T09:00:00|${today}T09:00:05|${today}T09:01:00|00:00:55|node4|None|0:0|$work||sbatch -p cpu --comment=row=r7 --wrap=python a.py" \
  "4311|4311|COMPLETED|cpu|raw2|${today}T09:10:00|${today}T09:10:00|${today}T09:11:00|00:01:00|node4|None|0:0|/elsewhere|row=r8,project=$work|sbatch --comment row=r8,project=$work y.sh" \
  "4312|4312|COMPLETED|cpu|raw3|${today}T09:20:00|${today}T09:20:00|${today}T09:21:00|00:01:00|node4|None|0:0|/elsewhere||sbatch z.sh"

jobs=$("$S" list jobs)
same "list jobs prints the jobs of this project, by working folder or comment" "4242 4300 4310 4311" "$(cut -f1 <<<"$jobs" | paste -sd' ')"
same "an array job sums its tasks: completed/running/pending/failed/total" \
  "4242	RUNNING	1/1/1/1/4	sweep	gpu	$today 10:00	$today 10:01	00:04:00	node1	-	${head:0:10}	$line4242	$prov" \
  "$(grep '^4242	' <<<"$jobs")"
same "a job sent with the batch command itself shows with its submit line and comment" \
  "4310	COMPLETED	-	raw	cpu	$today 09:00	$today 09:00	00:00:55	-	-	-	sbatch -p cpu --comment=row=r7 --wrap=python a.py	row=r7" \
  "$(grep '^4310	' <<<"$jobs")"
same "a comment accounting keeps is read from there" "row=r8,project=$work" "$(grep '^4311	' <<<"$jobs" | cut -f13)"
same "a cancelled job keeps its state" "CANCELLED" "$(grep '^4300	' <<<"$jobs" | cut -f2)"
same "list tasks shows a job only accounting knows" "4310	COMPLETED	$today 09:00	00:00:55	node4	-	0:0	$today 09:01	raw	-	-	-" "$("$S" list tasks 4310)"
all=$("$S" list jobs --all)
same "list jobs --all adds the jobs of other projects, unknown start as -" "5000	PENDING	-	other	cpu	$today 09:00	-" \
  "$(grep '^5000	' <<<"$all" | cut -f1-7)"
check "and those accounting alone knows" has "$(cut -f1 <<<"$all" | paste -sd' ')" "4312"
same "list jobs --state pending keeps pending jobs" "5000" "$("$S" list jobs --all --state pending | cut -f1)"
tasks=$("$S" list tasks 4242)
same "list tasks prints each task once" "4242_0 COMPLETED|4242_1 FAILED|4242_2 RUNNING|4242_3 PENDING" \
  "$(cut -f1,2 <<<"$tasks" | tr '\t\n' ' |' | sed 's/|$//')"
same "a pending task shows its expected start" "$today 12:00" "$(grep '^4242_3' <<<"$tasks" | cut -f3)"
same "a task ends with its name, CPUs, QOS and time limit, the limit as accounting writes it" "sweep 16 long 06:00:00|sweep 16 long 3-00:00:00" \
  "$(grep -e '^4242_2' -e '^4242_3' <<<"$tasks" | cut -f9- | tr '\t\n' ' |' | sed 's/|$//')"
same "list tasks --all adds the tasks of other projects" 5000 "$("$S" list tasks --all --state pending | cut -f1 | grep -v '^4242')"
same "list tasks ID_TASK keeps that task" "4242_1	FAILED	$today 10:01	00:02:00	node3	-	1:0	$today 10:03	sweep	-	-	-" "$("$S" list tasks 4242_1)"
same "an ended task shows its end, a running or pending one -" "$today 10:05|-|-" \
  "$(grep -e '^4242_0' -e '^4242_2' -e '^4242_3' <<<"$tasks" | cut -f8 | paste -sd'|')"

# a date date(1) cannot read is a usage error that names it, from --since and from jobs.since, on every list that reads it
mkdir "$SANDBOX/cfg" && printf '[jobs]\nsince = "not a day"\n' >"$SANDBOX/cfg/config.toml"
for cmd in "list jobs" "list logs"; do
  err=$("$S" $cmd --since 'last blue moon' 2>&1 >/dev/null) && rc=0 || rc=$?
  same "$cmd --since names a bad date and exits 2" "2 slurmctl: $cmd: not a date: last blue moon" "$rc $err"
done
for cmd in "list jobs" "list tasks" "list usage" "list logs"; do
  err=$(SLURMCTL_CONFIG_DIR=$SANDBOX/cfg "$S" $cmd 2>&1 >/dev/null) && rc=0 || rc=$?
  same "$cmd names a bad jobs.since and exits 2" "2 slurmctl: $cmd: not a date: not a day" "$rc $err"
done

rows "$STUBS/squeue.db" \
  "1001|1001||1001|PENDING|cpu|a|${today}T09:00:00|N/A|0:00||Priority|/elsewhere|/elsewhere/a.sh|" \
  "1002_3|1002|3|1005|PENDING|cpu|b|${today}T09:00:00|N/A|0:00||Priority|/elsewhere|/elsewhere/b.sh|"
active=$("$S" list jobs --all --state active)
same "list jobs | cancel -n reads back the ids list jobs prints" "$(cut -f1 <<<"$active")" "$(printf '%s\n' "$active" | "$S" cancel -n)"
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
out=$("$S" cancel 4300 1001 2>/dev/null) && rc=0 || rc=$?
check "cancel of a job the queue lacks fails and cancels the others" test "$rc" = 1 -a "$out" = 1001

echo 4260 >"$STUBS/sbatch.out"
before=$(tree_sum "$XDG_STATE_HOME"; grep -c '^sbatch' "$STUB_LOG")
dry=$("$S" resubmit -n 4242 2>/dev/null)
check "resubmit -n prints the batch command with the failed tasks" has "$dry" "--array=1 run.slurm data.csv"
same "resubmit -n submits and writes nothing" "$before" "$(tree_sum "$XDG_STATE_HOME"; grep -c '^sbatch' "$STUB_LOG")"
same "resubmit prints the new job id" 4260 "$("$S" resubmit 4242 2>/dev/null)"
check "resubmit sends the job's submit line again with the failed tasks" has "$(last sbatch)" "--partition=gpu --time=1:00:00 --array=1 run.slurm data.csv"
same "and a comment of the commit it is sent from" "$prov" "$(word_of "$(last sbatch)" comment)"
"$S" resubmit 4399 2>/dev/null && rc=0 || rc=$?
check "resubmit of a job accounting lacks fails" test "$rc" = 1
same "list jobs | resubmit reads the ids on stdin" 4260 "$("$S" list jobs 4242 | "$S" resubmit 2>/dev/null)"
acct 4314 FAILED "$work" "" "sbatch -p cpu -J my job --comment=row=r7 --wrap=python a.py --x 1"
eval "w=($("$S" resubmit -n 4314 2>/dev/null))"
same "resubmit of a job the batch command sent keeps its options, its comment and its job text" \
  "sbatch --parsable --comment=$prov,row=r7 --output=$L/$today/%j.out --error=$L/$today/%j.err --partition=cpu --job-name=my job --wrap=python a.py --x 1" \
  "${w[*]}"
acct 4315_0 COMPLETED "$work" "" "$(line_of "$lines_call")"
acct 4315_1 FAILED "$work" "" "$(line_of "$lines_call")"
eval "w=($("$S" resubmit -n 4315 2>/dev/null))"
same "resubmit of command lines on stdin sends the same lines" "$(word_of "$lines_call" wrap)" "$(word_of "$(shq "${w[@]}")" wrap)"
check "as the array of the failed lines" has "${w[*]}" "--job-name=train --array=1 --wrap="
git -c user.name=t -c user.email=t@t commit -q --allow-empty -m two
err=$("$S" resubmit -n 4242 2>&1 >/dev/null)
check "resubmit says when HEAD moved since the submit" has "$err" "4242: submitted at ${head:0:10}; HEAD is now $(git rev-parse HEAD | cut -c1-10)"
head=$(git rev-parse HEAD) prov="commit=$head,branch=$branch,remote=git@host:a/b.git,project=$work"

# the words of -- CMD come back from the submit line Slurm keeps, so that resubmit sends the job as submit sent it
bad=0
for i in $(seq 1 25); do
  words=("a b" "'" '"' '$x' '\' "$(head -c 12 /dev/urandom | LC_ALL=C tr -dc 'a-z \047"$\\&;|*?~')" "-$i" "" $'t\tu' $'l1\nl2')
  echo $((8000 + i)) >"$STUBS/sbatch.out"
  "$S" submit -- "${words[@]}" >/dev/null
  call=$(last sbatch)
  acct $((8000 + i)) FAILED "$work" "" "$(line_of "$call")"
  eval "a1=($call)"
  eval "a2=($("$S" resubmit -n $((8000 + i)) 2>/dev/null))"
  [ "$(printf '%q\n' "${a1[@]}")" = "$(printf '%q\n' "${a2[@]}")" ] || { bad=1; printf '      %q\n' "${a1[@]}" "--" "${a2[@]}"; }
done
check "25 random commands come back from their submit line: resubmit sends what submit sent" test "$bad" = 0

# provenance: what submit puts in the comment comes back from list jobs, out of the comment field where accounting
# keeps it, and out of the submit line where it does not
item() { C=$1 K=$2 awk "$AWK_COMMENT"'BEGIN { printf "%s", cget(ENVIRON["C"], ENVIRON["K"]) }'; }
rand() { head -c 24 /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9 \t%=:/\047"$\\&;|*?~' | sed 's/%/%z/g'; }
bad=0
for i in $(seq 1 20); do
  r=$(rand) u=$(rand)
  echo $((9000 + i)) >"$STUBS/sbatch.out"
  "$S" submit "--comment=row=$r,run=$u" -- true >/dev/null
  call=$(last sbatch)
  keep=
  [ $((i % 2)) = 0 ] || keep=$(word_of "$call" comment)
  acct $((9000 + i)) COMPLETED /elsewhere "$keep" "$(line_of "$call")"
  rec=$("$S" list jobs $((9000 + i)))
  c=$(tsv_unesc "$(cut -f13 <<<"$rec")")
  [ "$(cut -f11 <<<"$rec")" = "${head:0:10}" ] || { bad=1; echo "      commit: $rec"; }
  [ "$(item "$c" row)" = "$r" ] && [ "$(item "$c" run)" = "$u" ] && [ "$(item "$c" project)" = "$work" ] ||
    { bad=1; printf '      %q %q: %s\n' "$r" "$u" "$rec"; }
  "$S" list jobs | cut -f1 | grep -x $((9000 + i)) >/dev/null || { bad=1; echo "      $((9000 + i)) is not of this project"; }
done
check "20 random row and run ids come back from list jobs, with the commit and project" test "$bad" = 0

# -n of each writer writes nothing and calls no command that changes a job
before=$(tree_sum "$XDG_STATE_HOME"; tree_sum "$XDG_DATA_HOME"; grep -c -e '^sbatch' -e '^scancel' -e '^scontrol update' "$STUB_LOG")
"$S" -n submit -p gpu run.slurm >/dev/null
printf '%s\n' "$active" | "$S" cancel -n >/dev/null 2>&1
"$S" -n resubmit 4242 4314 >/dev/null 2>&1
"$S" list jobs 4315 8001 | "$S" resubmit -n >/dev/null 2>&1
"$S" -n update 4242 TimeLimit=2:00:00 >/dev/null 2>&1
same "-n of submit, cancel, resubmit and update writes nothing" "$before" \
  "$(tree_sum "$XDG_STATE_HOME"; tree_sum "$XDG_DATA_HOME"; grep -c -e '^sbatch' -e '^scancel' -e '^scontrol update' "$STUB_LOG")"

# job ids that read as one number are two ids
acct 12345678901234567890 COMPLETED "$work" "" "sbatch x.sh"
for twin in 4242:04242 4242:04242_1 12345678901234567890:12345678901234567891; do
  one=${twin%%:*} two=${twin#*:}
  err=$("$S" list jobs "$one" "$two" 2>&1 >/dev/null) && rc=0 || rc=$?
  check "list jobs $one $two finds no job $two" test "$rc" = 1 -a "$(grep -c "no job $two;" <<<"$err")" = 1
done
"$S" resubmit -n 04242 >/dev/null 2>&1 && rc=0 || rc=$?
check "resubmit 04242 finds no job 4242" test "$rc" = 1

# a project whose path holds \t or \\ lists the job its comment names as its project and the one queued there
cat >"$SANDBOX/bin/scontrol" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in "show job") echo "JobId=${*: -1} JobName=x" ;; *) echo 'ClusterName = truba' ;; esac
EOF
n=6000
for dir in 'p\tq' 'p\\q'; do
  mkdir "$SANDBOX/$dir" && cd "$SANDBOX/$dir"
  echo $n >"$STUBS/sbatch.out"
  "$S" submit -- true >/dev/null
  c=$(word_of "$(last sbatch)" comment)
  table "$STUBS/squeue.db" JobArrayID ArrayJobID JobID State Partition Name SubmitTime WorkDir Command Comment
  rows "$STUBS/squeue.db" "$n|$n|$n|PENDING|cpu|true|${today}T09:00:00|/elsewhere|-|$c" \
    "$((n + 1))|$((n + 1))|$((n + 1))|PENDING|cpu|q|${today}T09:00:00|$(pwd -P)|x.sh|"
  same "list jobs in $dir lists the job its comment names and the one queued there" "$n $((n + 1))" \
    "$("$S" list jobs | cut -f1 | paste -sd' ')"
  same "list settings in $dir reads the same jobs" "$n $((n + 1))" "$("$S" list settings | cut -f1 | sort -u | paste -sd' ')"
  cd "$work"
  n=$((n + 10))
done
finish
