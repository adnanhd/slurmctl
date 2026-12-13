#!/usr/bin/env bash
# The logs of jobs where Slurm says they are, from the queue and accounting, plain or packed into an image per week or
# month, and the day folders submit sends logs to.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
L=$XDG_STATE_HOME/slurmctl/logs
today=$(date +%Y-%m-%d) m0=$(date +%Y-%m) w0=$(date +%G-W%V)
d1=$(date -d "$(date +%Y-%m-15) -1 month" +%Y-%m-20) d2=$(date -d "$(date +%Y-%m-15) -2 months" +%Y-%m-03)
m1=${d1:0:7} m2=${d2:0:7}
mkdir -p "$L/$d2" "$L/$d1" "$L/$today" "$work/logs"
echo "out of 1001" >"$L/$d2/1001.out"
echo "err of 1001" >"$L/$d2/1001.err"
for f in 1002_1.out 1002_1.err 1002_2.out 1002.gpu.tsv; do echo "$f" >"$L/$d1/$f"; done
echo running >"$L/$today/1003.out"
echo ended >"$L/$today/1004.out"
echo "custom of 1005" >"$work/custom-train-1005.log"
echo "default of 1006" >"$work/slurm-1006.out"
echo "out of 1007_4" >"$work/logs/alice-1007_4.out"
echo "err of 1007_4" >"$work/logs/alice-1007_4.err"
echo other >"$L/$today/2000.out"
printf '#!/bin/bash\n#SBATCH -o logs/%%u-%%A_%%a.out\n#SBATCH --error=logs/%%u-%%A_%%a.err\necho\n' >sub.sh
# accounting without the fields of the logs, as Slurm 23.02 of cuda-ui keeps it: jobs submit sent to the day folders,
# an array among them; a running job; jobs sent with the batch command itself, logging where -o, the #SBATCH lines
# of the script or Slurm's default name them; a pending job; and a job of another project
table "$STUBS/sacct.db" JobID JobIDRaw State End JobName NodeList WorkDir Comment StdOut StdErr SubmitLine
rows "$STUBS/sacct.db" \
  "1001|1001|COMPLETED|${d2}T10:00:00|w|node1|$work||||sbatch --parsable --output=$L/$d2/%j.out --error=$L/$d2/%j.err --wrap=exec true" \
  "1002_1|1010|FAILED|${d1}T10:00:00|sweep|node2|$work||||sbatch --parsable --output=$L/$d1/%A_%a.out --error=$L/$d1/%A_%a.err --array=1-2 --wrap=exec true" \
  "1002_2|1011|COMPLETED|${d1}T11:00:00|sweep|node3|$work||||sbatch --parsable --output=$L/$d1/%A_%a.out --error=$L/$d1/%A_%a.err --array=1-2 --wrap=exec true" \
  "1003|1003|RUNNING|Unknown|t|node1|$work||||sbatch --parsable --output=$L/$today/%j.out --error=$L/$today/%j.err --wrap=exec sleep 9" \
  "1004|1004|COMPLETED|${today}T09:00:00|t|node1|$work||||sbatch --parsable --output=$L/$today/%j.out --error=$L/$today/%j.err --wrap=exec true" \
  "1005|1005|COMPLETED|${today}T09:00:00|train|node1|$work||||sbatch -o custom-%x-%j.log run.sh" \
  "1006|1006|COMPLETED|${today}T09:00:00|x|node1|$work||||sbatch run.sh" \
  "1007_4|1012|COMPLETED|${today}T09:00:00|x|node[1-2]|$work||||sbatch --array=4 sub.sh" \
  "1009|1009|PENDING|Unknown|x|None assigned|$work||||sbatch run.sh" \
  "2000|2000|COMPLETED|${today}T09:00:00|x|node1|/elsewhere||||sbatch --output=$L/$today/%j.out --wrap=true"
table "$STUBS/squeue.db" JobArrayID ArrayJobID JobID State Name NodeList WorkDir SubmitTime STDOUT STDERR
rows "$STUBS/squeue.db" \
  "1003|1003|1003|RUNNING|t|node1|$work|${today}T08:00:00|$L/$today/%j.out|$L/$today/%j.err" \
  "1009|1009|1009|PENDING|x||$work|${today}T08:30:00|$work/slurm-%j.out|"

out=$("$S" list logs)
same "list logs prints the out and err of each started task of this project's jobs" \
  "1001.err 1001.out 1002_1.err 1002_1.out 1002_2.out 1003.out 1004.out 1005.out 1006.out 1007_4.err 1007_4.out" \
  "$(cut -f1 <<<"$out" | sort | paste -sd' ')"
same "each plain, with its size, time and path" "1001.out	plain	12	$L/$d2/1001.out" "$(grep '^1001.out' <<<"$out" | cut -f1-3,5)"
same "a log -o names in the working folder, by the job's name and id" "$work/custom-train-1005.log" "$(grep '^1005' <<<"$out" | cut -f5)"
same "a log of Slurm's default name" "$work/slurm-1006.out" "$(grep '^1006' <<<"$out" | cut -f5)"
same "a log the #SBATCH lines of the script name, by user, job and task" "$work/logs/alice-1007_4.err $work/logs/alice-1007_4.out" \
  "$(grep '^1007' <<<"$out" | cut -f5 | sort | paste -sd' ')"
check "list logs asks accounting for the user's jobs since jobs.since" grep -q '^sacct .* -u alice -S [0-9-]*T' "$STUB_LOG"
same "list logs --all adds the jobs of other projects" "2000.out" "$("$S" list logs --all | cut -f1 | grep '^2')"
same "list logs ID keeps the logs of that job" "1002_1.err 1002_1.out 1002_2.out" "$("$S" list logs 1002 | cut -f1 | sort | paste -sd' ')"
same "list logs ID_TASK keeps the logs of that task" "1002_1.err 1002_1.out" "$("$S" list logs 1002_1 | cut -f1 | sort | paste -sd' ')"
same "list logs ID of another project needs no --all" "2000.out" "$("$S" list logs 2000 | cut -f1)"
"$S" list logs 1009 2>/dev/null && rc=0 || rc=$?
check "a pending job has no logs" test "$rc" = 1
same "cat prints a plain log" "err of 1001" "$("$S" cat 1001.err)"
same "cat prints a log the out and err share once" "custom of 1005" "$("$S" cat 1005 2>/dev/null)"
same "cat finds a file of the day folders named for the job" "1002.gpu.tsv" "$("$S" cat 1002.gpu.tsv)"

# a running job: the queue's patterns, its first node for %N
rows "$STUBS/squeue.db" "1013|1013|1013|RUNNING|t|node[3-4],gpu1|$work|${today}T08:00:00|$work/n-%N-%j.out|"
rows "$STUBS/sacct.db" "1013|1013|RUNNING|Unknown|t|node[3-4],gpu1|$work||||sbatch -o elsewhere.out run.sh"
echo "on node3" >"$work/n-node3-1013.out"
same "a running job logs where the queue says, its first node for %N" "1013.out	$work/n-node3-1013.out" \
  "$("$S" list logs 1013 | cut -f1,5)"

before=$(tree_sum "$L"; tree_sum "$work") project=$(tree_sum "$work")
cmd=$("$S" list logs --plain | "$S" pack logs -n) && rc=0 || rc=$?
check "pack logs -n outside a job prints the packer job" has "$cmd" "--dependency=singleton"
check "the packer job runs pack logs with the period and the jobs with logs in the day folders" \
  has "$cmd" "pack logs --period month 1001 1002 1003 1004'"
check "a job whose plain logs are all in its project folder is no error" test "$rc" = 0
check "pack logs -n submits nothing" not_called sbatch
same "pack logs -n changes no file" "$before" "$(tree_sum "$L"; tree_sum "$work")"
echo 77 >"$STUBS/sbatch.out"
same "pack logs outside a job prints the packer's job id" 77 "$("$S" list logs --plain | "$S" pack logs)"
check "the packer job is a singleton named by pack.name" grep -q -- '--job-name=slurmctl-pack --dependency=singleton' "$STUB_LOG"
check "pack logs --period week passes the period to the packer" has "$("$S" pack logs -n --period week 1001)" "pack logs --period week 1001"
"$S" pack logs -n --period year 1001 2>/dev/null && rc=0 || rc=$?
check "pack logs --period takes week or month" test "$rc" = 2
same "pack logs outside a job packs nothing itself" "$before" "$(tree_sum "$L" | grep -v -e ' \./'"$today"'/77\.' -e ' \./\.days\.lock$'; tree_sum "$work")"

export SLURM_JOB_ID=9
plan=$("$S" pack logs -n 1001 1002 1003 1004 1005 1006 1007)
same "pack logs -n in a job prints each file of the day folders named for a job, with the image of its day" \
  "1001.err	$L/$m2.sqfs|1001.out	$L/$m2.sqfs|1002.gpu.tsv	$L/$m1.sqfs|1002_1.err	$L/$m1.sqfs|1002_1.out	$L/$m1.sqfs|1002_2.out	$L/$m1.sqfs|1004.out	$L/$m0.sqfs" \
  "$(sort <<<"$plan" | paste -sd'|')"
check "pack logs -n in a job leaves out a job of the queue" test "$(grep -c '^1003' <<<"$plan")" = 0
same "pack logs -n in a job changes no file" "$before" "$(tree_sum "$L" | grep -v -e ' \./'"$today"'/77\.' -e ' \./\.days\.lock$'; tree_sum "$work")"
packed=$("$S" pack logs 1001 1002 1003 1004 1005 1006 1007 2>/dev/null)
same "pack logs prints each packed log and its image" "$plan" "$packed"
check "an image per month of the day folders" test -f "$L/$m2.sqfs" -a -f "$L/$m1.sqfs" -a -f "$L/$m0.sqfs"
same "each file in the image under its day folder" "$d1/1002_1.out" \
  "$(unsquashfs -lln "$L/$m1.sqfs" | awk '{ print $NF }' | sed -n 's|^squashfs-root/||p' | grep '1002_1\.out$')"
check "packed logs leave their folder" test ! -e "$L/$d1/1002_1.out"
same "pack logs leaves a plain log of a project folder as it is" "$project" "$(tree_sum "$work")"
check "an emptied day folder goes" test ! -d "$L/$d1" -a ! -d "$L/$d2"
check "a job of the queue keeps its log" test -f "$L/$today/1003.out"
check "no stage or copy stays" test -z "$(find "$L" -name '.stage' -o -name '*.new')"
same "list logs shows packed logs" 6 "$("$S" list logs | grep -c '	packed	')"
same "and where each is" "1002_1.err	packed	$L/$m1.sqfs:$d1/1002_1.err" "$("$S" list logs 1002_1 | grep err | cut -f1,2,5)"
same "list logs --plain leaves them out" "1003.out 1005.out 1006.out 1007_4.err 1007_4.out 1013.out" \
  "$("$S" list logs --plain | cut -f1 | sort | paste -sd' ')"
same "cat extracts a packed log" "1002_1.err" "$("$S" cat 1002_1.err)"
same "cat of a job prints each of its logs" "out of 1001" "$("$S" cat 1001.out 2>/dev/null)"
same "cat extracts a packed file named for the job" "1002.gpu.tsv" "$("$S" cat 1002.gpu.tsv)"
same "cat prints the log of the working folder" "custom of 1005" "$("$S" cat 1005 2>/dev/null)"
"$S" cat -f 1001 2>/dev/null && rc=0 || rc=$?
check "cat -f of a packed log fails" test "$rc" = 1

rows "$STUBS/sacct.db" "1014|1014|COMPLETED|${today}T09:00:00|t|node1|$work||||sbatch --output=$L/$today/%j.out --wrap=true" \
  "1015|1015|COMPLETED|${today}T09:00:00|t|node1|$work||||sbatch --output=$L/$today/%j.out --wrap=true"
echo later >"$L/$today/1014.out"
"$S" pack logs 1014 >/dev/null 2>&1
same "packing again appends to the month image" "1004.out 1014.out" \
  "$("$S" list logs | awk -F'\t' '$2 == "packed" && $5 ~ /'"$m0"'.sqfs/ { print $1 }' | sort | paste -sd' ')"
echo weekly >"$L/$today/1015.out"
same "pack logs --period week folds into the image of the week" "1015.out	$L/$w0.sqfs" "$("$S" pack logs --period week 1015 2>/dev/null)"
same "list logs reads week and month images" "packed	$L/$w0.sqfs:$today/1015.out" "$("$S" list logs 1015 | cut -f2,5)"
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[pack]\nperiod = "week"\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
check "pack.period sets the period of the packer job" has "$(unset SLURM_JOB_ID; "$S" pack logs -n 1003 2>/dev/null)" "--period week"
rm "$XDG_CONFIG_HOME/slurmctl/config.toml"

# a day folder packed into its image once more goes in as DAY_1, where list logs and cat find its files
mkdir -p "$L/$d2" && echo "late of 3001" >"$L/$d2/3001.out"
rows "$STUBS/sacct.db" "3001|3001|COMPLETED|${d2}T09:00:00|t|node1|$work||||sbatch --output=$L/$d2/%j.out --wrap=true"
"$S" pack logs 3001 >/dev/null 2>&1
same "list logs finds a log of a day folder packed again" "3001.out	packed	$L/$m2.sqfs:${d2}_1/3001.out" "$("$S" list logs 3001 | cut -f1,2,5)"
same "cat extracts it" "late of 3001" "$("$S" cat 3001.out)"

printf '[logs]\nkeep_months = 2\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
rows "$STUBS/sacct.db" "1016|1016|COMPLETED|${today}T09:00:00|t|node1|$work||||sbatch --output=$L/$today/%j.out --wrap=true"
echo more >"$L/$today/1016.out"
"$S" pack logs 1016 >/dev/null 2>&1
check "keep_months deletes the older images whole" test ! -e "$L/$m2.sqfs" -a -e "$L/$m1.sqfs" -a -e "$L/$w0.sqfs"
printf '[logs]\nkeep_logs = 3\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
rows "$STUBS/sacct.db" "1017|1017|COMPLETED|${today}T09:00:00|t|node1|$work||||sbatch --output=$L/$today/%j.out --wrap=true"
echo last >"$L/$today/1017.out"
"$S" pack logs --period week 1017 >/dev/null 2>&1
check "keep_logs deletes the oldest images and keeps the newest" test ! -e "$L/$m1.sqfs" -a ! -e "$L/$m0.sqfs" -a -e "$L/$w0.sqfs"
rm "$XDG_CONFIG_HOME/slurmctl/config.toml"
unset SLURM_JOB_ID

# accounting with the fields of the logs, as Slurm 26.05 of imagelab keeps them
printf 'Account AdminComment\nStdErr StdIn StdOut\n' >"$STUBS/sacct.helpformat"
rows "$STUBS/sacct.db" "1020|1020|COMPLETED|${today}T09:00:00|fit|node1|$work||$work/o/%x_%j.log|(null)|sbatch run.sh" \
  "1021_2|1022|FAILED|${today}T09:00:00|fit|node1|$work||$work/o/%A-%a-%b.out|$work/o/%A-%a.err|sbatch run.sh"
mkdir -p "$work/o"
echo "fit log" >"$work/o/fit_1020.log"
echo "task 2" >"$work/o/1021-2-2.out"
echo "task 2 err" >"$work/o/1021-2.err"
same "accounting's pattern of the out names the log, which the err shares without its own" "1020.out	$work/o/fit_1020.log" \
  "$("$S" list logs 1020 | cut -f1,5)"
same "and %A %a %b of an array task" "1021_2.err	$work/o/1021-2.err|1021_2.out	$work/o/1021-2-2.out" \
  "$("$S" list logs 1021 | cut -f1,5 | sort | paste -sd'|')"
rows "$STUBS/sacct.db" "1023|1023|COMPLETED|${today}T09:00:00|t|node1|$work||$work/o/s-%s-%j.out||sbatch run.sh"
echo "step" >"$work/o/s-batch-1023.out"
same "a field only Slurm fills in matches any text" "$work/o/s-batch-1023.out" "$("$S" list logs 1023 | cut -f5)"
rm "$STUBS/sacct.helpformat"

# ids that read as one number are two ids
rows "$STUBS/sacct.db" "100|100|COMPLETED|${today}T09:00:00|t|node1|$work||||sbatch -o custom.log x.sh"
echo "custom of 100" >"$work/custom.log"
echo "bare 100" >"$L/$today/100"
same "list logs 100 keeps the log of job 100" "100.out" "$("$S" list logs 100 | cut -f1)"
same "cat 100 prints the log of job 100" "custom of 100" "$("$S" cat 100)"
for id in 0100 1e2 100.0 +100; do
  "$S" list logs "$id" >/dev/null 2>&1 && rc=0 || rc=$?
  check "list logs $id finds no log of 100" test "$rc" = 1
  out=$("$S" cat "$id" 2>/dev/null) && rc=0 || rc=$?
  check "cat $id prints no log of 100" test "$rc" = 1 -a -z "$out"
done

# a logs folder whose path holds \t or \\ stays one field of each record that names it
for dir in 'l\tz' 'l\\z'; do
  L2=$SANDBOX/$dir
  mkdir -p "$L2/$today" && echo x >"$L2/$today/2001.out"
  printf '[logs]\ndir = "%s"\n' "$L2" >"$XDG_CONFIG_HOME/slurmctl/config.toml"
  table "$STUBS/sacct.db" JobID JobIDRaw State End JobName NodeList WorkDir Comment SubmitLine
  rows "$STUBS/sacct.db" "2001|2001|COMPLETED|${today}T09:00:00|t|node1|$work||sbatch --output=$L2/$today/%j.out --wrap=true"
  same "pack logs -n in a job under $dir names the image" "2001.out	$L2/$m0.sqfs" "$(SLURM_JOB_ID=9 "$S" pack logs -n 2001)"
  SLURM_JOB_ID=9 "$S" pack logs 2001 >/dev/null 2>&1
  same "list logs under $dir names the image of a packed log" "2001.out	packed	$L2/$m0.sqfs:$today/2001.out" \
    "$("$S" list logs 2001 | cut -f1,2,5)"
  same "cat under $dir extracts it" x "$("$S" cat 2001)"
done
rm "$XDG_CONFIG_HOME/slurmctl/config.toml"

# every string survives a record and its unescaping
SLURMCTL_HOME=$ROOT
. "$ROOT/lib/core.sh"
bad=0
for i in $(seq 1 60); do
  v=$(head -c 40 /dev/urandom | tr -d '\0' | LC_ALL=C tr '\200-\377' 'a-z')
  v=${v:0:i % 40 + 1}$'\t\\x\n\r\\t'$i
  r=$(record "$v" x)
  [ "$(awk -F'\t' '{ print NF }' <<<"$r")" = 2 ] || bad=1
  [ "$(tsv_unesc "${r%	x}")" = "$v" ] || bad=1
done
check "60 random values survive record and tsv_unesc" test "$bad" = 0
finish
