#!/usr/bin/env bash
# Jobs sent with the batch command itself, without a comment, a day folder or a sampler, and the job number of one task of
# an array, which %j, SLURM_JOB_ID and squeue -o %A give: every command that takes an id takes them as any other.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
today=$(date +%Y-%m-%d)
# sbatch's array 500 of two tasks, 501 the number of task 0 and 500 that of task 1, and the single job 510; 501 failed, the
# others run
table "$STUBS/sacct.db" JobID JobIDRaw State JobName Submit Start End Elapsed ElapsedRaw AllocCPUS NNodes ReqMem AllocTRES QOS Timelimit WorkDir SubmitLine
when="${today}T09:00:00|${today}T09:00:00"
rows "$STUBS/sacct.db" \
  "500_0|501|FAILED|bare|$when|${today}T09:20:00|00:20:00|1200|4|1|8G|cpu=4|normal|1-00:00:00|$work|sbatch --array=0-1 -o own-%A_%a.txt x.sh" \
  "500_1|500|RUNNING|bare|$when|Unknown|00:20:00|1200|4|1|8G|cpu=4|normal|1-00:00:00|$work|sbatch --array=0-1 -o own-%A_%a.txt x.sh" \
  "510|510|RUNNING|one|$when|Unknown|00:20:00|1200|4|1|8G|cpu=4|normal|1-00:00:00|$work|sbatch y.sh"
table "$STUBS/squeue.db" JobArrayID ArrayJobID ArrayTaskID JobID State Name SubmitTime StartTime TimeUsed CPUs QOS TimeLimit WorkDir STDOUT
rows "$STUBS/squeue.db" "500_1|500|1|500|RUNNING|bare|$when|20:00|4|normal|1-00:00:00|$work|$work/own-%A_%a.txt" \
  "510|510||510|RUNNING|one|$when|20:00|4|normal|1-00:00:00|$work|$work/slurm-%j.out"
printf '%s\n' '500.batch|cpu=00:40:00|energy=0|1024K|512K' '510.batch|cpu=00:20:00|energy=0|1024K|512K' >"$STUBS/sstat.out"
echo "task 0" >own-500_0.txt
echo "task 1" >own-500_1.txt
echo "single" >slurm-510.out
printf '#!/bin/sh\n' >x.sh
echo 600 >"$STUBS/sbatch.out"
printf '#!/usr/bin/env bash\necho "JobId=${!#} JobName=bare TimeLimit=1-00:00:00"\n' >"$SANDBOX/bin/scontrol"

same "list jobs lists them, without a commit and a comment" "500 RUNNING 0/1/0/1/2 bare - -|510 RUNNING - one - -" \
  "$("$S" list jobs | awk -F'\t' '{ print $1, $2, $3, $4, $11, $13 }' | paste -sd'|')"
same "list tasks lists them as any task" "500_0 FAILED bare 4 normal 1-00:00:00|500_1 RUNNING bare 4 normal 1-00:00:00|510 RUNNING one 4 normal 1-00:00:00" \
  "$("$S" list tasks | awk -F'\t' '{ print $1, $2, $9, $10, $11, $12 }' | paste -sd'|')"
same "list usage reads their use" "500_0 0.00|500_1 0.50|510 0.25" "$("$S" list usage | cut -f1,5 | tr '\t\n' ' |' | sed 's/|$//')"
same "list logs finds the files that the batch command names" "500_0.out 500_1.out 510.out" "$("$S" list logs | cut -f1 | sort | paste -sd' ')"

same "list jobs of a task's number lists its array" "500 0/1/0/1/2" "$("$S" list jobs 501 | awk -F'\t' '{ print $1, $3 }')"
same "list tasks of a task's number lists that task" 500_0 "$("$S" list tasks 501 | cut -f1)"
same "the number of the last task is that of the array, which stands for all of it" "500_0 500_1" "$("$S" list tasks 500 | cut -f1 | paste -sd' ')"
same "list usage takes it" 500_0 "$("$S" list usage 501 | cut -f1)"
same "list logs takes it" "500_0.out" "$("$S" list logs 501 | cut -f1)"
same "cat takes it, with a stream too" "task 0|task 0" "$("$S" cat 501)|$("$S" cat 501.out)"
same "list settings takes it" "501	JobName	bare" "$("$S" list settings 501 | grep JobName)"
same "update takes it" "501	TimeLimit	2-00:00:00" "$("$S" update -n 501 TimeLimit=2-00:00:00)"
same "resubmit sends that task again" "--array=0" "$("$S" resubmit -n 501 2>&1 | grep -oE -- '--array=[^ ]*')"
rows "$STUBS/squeue.db" "500_2|500|2|502|RUNNING|bare|$when|20:00|4|normal|1-00:00:00|$work|$work/own-%A_%a.txt"
same "cancel cancels it" "502 scancel 502" "$("$S" cancel 502) $(grep '^scancel' "$STUB_LOG")"
"$S" list tasks 509 2>/dev/null && rc=0 || rc=$?
check "a number that no job has is an error still" test "$rc" = 1
finish
