#!/usr/bin/env bash
# The logs of jobs where Slurm says they are, from the queue and accounting, and the other files of the day folders that
# submit sends logs to.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
L=$XDG_STATE_HOME/slurmctl/logs
today=$(date +%Y-%m-%d) d1=$(date -d "$(date +%Y-%m-15) -1 month" +%Y-%m-20) d2=$(date -d "$(date +%Y-%m-15) -2 months" +%Y-%m-03)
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
same "each with its size, time and path" "1001.out	12	$L/$d2/1001.out" "$(grep '^1001.out' <<<"$out" | cut -f1,2,4)"
same "a log -o names in the working folder, by the job's name and id" "$work/custom-train-1005.log" "$(grep '^1005' <<<"$out" | cut -f4)"
same "a log of Slurm's default name" "$work/slurm-1006.out" "$(grep '^1006' <<<"$out" | cut -f4)"
same "a log the #SBATCH lines of the script name, by user, job and task" "$work/logs/alice-1007_4.err $work/logs/alice-1007_4.out" \
  "$(grep '^1007' <<<"$out" | cut -f4 | sort | paste -sd' ')"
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
  "$("$S" list logs 1013 | cut -f1,4)"

# accounting with the fields of the logs, as Slurm 26.05 of imagelab keeps them
printf 'Account AdminComment\nStdErr StdIn StdOut\n' >"$STUBS/sacct.helpformat"
rows "$STUBS/sacct.db" "1020|1020|COMPLETED|${today}T09:00:00|fit|node1|$work||$work/o/%x_%j.log|(null)|sbatch run.sh" \
  "1021_2|1022|FAILED|${today}T09:00:00|fit|node1|$work||$work/o/%A-%a-%b.out|$work/o/%A-%a.err|sbatch run.sh"
mkdir -p "$work/o"
echo "fit log" >"$work/o/fit_1020.log"
echo "task 2" >"$work/o/1021-2-2.out"
echo "task 2 err" >"$work/o/1021-2.err"
same "accounting's pattern of the out names the log, which the err shares without its own" "1020.out	$work/o/fit_1020.log" \
  "$("$S" list logs 1020 | cut -f1,4)"
same "and %A %a %b of an array task" "1021_2.err	$work/o/1021-2.err|1021_2.out	$work/o/1021-2-2.out" \
  "$("$S" list logs 1021 | cut -f1,4 | sort | paste -sd'|')"
rows "$STUBS/sacct.db" "1023|1023|COMPLETED|${today}T09:00:00|t|node1|$work||$work/o/s-%s-%j.out||sbatch run.sh"
echo "step" >"$work/o/s-batch-1023.out"
same "a field only Slurm fills in matches any text" "$work/o/s-batch-1023.out" "$("$S" list logs 1023 | cut -f4)"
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
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
for dir in 'l\tz' 'l\\z'; do
  L2=$SANDBOX/$dir
  mkdir -p "$L2/$today" && echo x >"$L2/$today/2001.out"
  printf '[logs]\ndir = "%s"\n' "$L2" >"$XDG_CONFIG_HOME/slurmctl/config.toml"
  table "$STUBS/sacct.db" JobID JobIDRaw State End JobName NodeList WorkDir Comment SubmitLine
  rows "$STUBS/sacct.db" "2001|2001|COMPLETED|${today}T09:00:00|t|node1|$work||sbatch --output=$L2/$today/%j.out --wrap=true"
  same "list logs under $dir names the file" "2001.out	$L2/$today/2001.out" "$("$S" list logs 2001 | cut -f1,4)"
  same "cat under $dir prints it" x "$("$S" cat 2001)"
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
