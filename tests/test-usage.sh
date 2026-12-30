#!/usr/bin/env bash
# list usage: CPU, memory, disk, network and GPU use from accounting, sstat, nvidia-smi and GPU series, with flags.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
L=$XDG_STATE_HOME/slurmctl/logs
day=$(date +%Y-%m-%d)
# account: the table of sacct, its header and the rows on stdin; row FIELD...: one row, of the 18 fields of the header or its first ones
account() {
  table "$STUBS/sacct.db" JobID JobIDRaw State ElapsedRaw AllocCPUS NNodes TotalCPU ReqMem MaxRSS AveRSS TRESUsageInTot TRESUsageOutTot \
    TRESUsageInAve TRESUsageInMax AllocTRES WorkDir Comment SubmitLine
  cat >>"$STUBS/sacct.db"
}
row() { (IFS=$'\t'; printf '%s\n' "$*"); }
# sstat knows no --delimiter, as that of 23.02 and 26.05, and lists every task of an array for the number of its last one
cat >"$SANDBOX/bin/sstat" <<'EOF'
#!/usr/bin/env bash
for a; do case $a in --delimiter*) echo "sstat: unrecognized option '$a'" >&2; exit 1 ;; esac; done
{ printf 'sstat'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
cat "$STUBS/sstat.out"
exit "$(cat "$STUBS/sstat.rc" 2>/dev/null || echo 0)"
EOF
{
  row 7001 7001 COMPLETED 7724 16 1 07:36:47 110G "" "" "" "" "" "" cpu=16,gres/gpu=1,mem=110G,node=1 "$work"
  row 7001.batch 7001.batch COMPLETED 7724 16 1 07:36:47 "" 19645736K 19645736K cpu=07:36:47,energy=0,fs/disk=111497,mem=19645736K energy=0,fs/disk=2730 "" "" cpu=16,gres/gpu=1,mem=110G,node=1 ""
  row 7001.extern 7001.extern COMPLETED 7725 16 1 00:00.002 "" 0 0 cpu=00:00:00,fs/disk=7206 fs/disk=1 "" "" cpu=16 ""
  row 7002_3 7010 RUNNING 90868 64 1 00:00:00 875G "" "" "" "" "" "" cpu=64,gres/gpu=4,mem=875G,node=1 "$work"
  row 7002_3.batch 7010.batch RUNNING 90868 64 1 00:00:00 "" "" "" "" "" "" "" "" ""
  row 7003 7003 PENDING 0 0 1 00:00:00 96G "" "" "" "" "" "" "" "$work"
  row 7004 7004 COMPLETED 300 4 1 00:00:10 4G "" "" "" "" "" "" cpu=4,mem=4G,node=1 /elsewhere
} | account
table "$STUBS/squeue.db" ArrayJobID ArrayTaskID JobArrayID JobID State WorkDir
rows "$STUBS/squeue.db" "7002|3|7002_3|7010|RUNNING|$work" "7003|N/A|7003|7003|PENDING|$work" "7005|N/A|7005|7005|RUNNING|/elsewhere"
step="7010.batch|cpu=40-14:56:08,energy=0,fs/disk=101183,mem=29037616K|energy=0,fs/disk=2500|35187704K|5000000K"
printf '%s\n' "$step" "$step" >"$STUBS/sstat.out"
printf '%s\n' '0: 0, 10, 1000' '0: 1, 90, 3000' >"$STUBS/srun.out"
mkdir -p "$L/$day"
printf '%s\n' "100	-	n1	0	0	100	81559" "130	-	n1	0	0	100	81559" "160	-	n1	0	0	100	81559" \
  "190	-	n1	0	0	100	81559" "220	-	n1	0	90	200	81559" >"$L/$day/7001.gpu.tsv"

u=$("$S" list usage)
same "list usage prints the allocations of this folder" "7001 7002_3 7003" "$(cut -f1 <<<"$u" | tr '\n' ' ' | sed 's/ $//')"
same "an ended job: CPU share, memory, disk and its GPU series, with flags" \
  "7001	COMPLETED	02:08:44	16	0.22	118111600640	20117233664	20117233664	118703	2731	-	1	0.18	209715200	cpu-low,mem-low,gpu-low,gpu-spike" \
  "$(grep '^7001	' <<<"$u")"
same "a running job reads sstat" \
  "7002_3	RUNNING	1-01:14:28	64	0.60	939524096000	36032208896	5120000000	101183	2500	-	4	-	-	mem-low,mem-spike" \
  "$(grep '^7002_3	' <<<"$u")"
same "sstat is asked for its own delimiter, once for the running jobs of the project" "sstat -n -P -a -j 7010" "$(grep '^sstat' "$STUB_LOG" | cut -d' ' -f1-6)"
echo 1 >"$STUBS/sstat.rc"
err=$("$S" list usage 2>&1 >/dev/null)
same "a failure of sstat is said" "slurmctl: sstat failed; running jobs show what accounting holds" "$err"
rm "$STUBS/sstat.rc"
same "a pending job has no use yet" "7003	PENDING	00:00:00	0	-	103079215104	-	-	-	-	-	0	-	-	-" "$(grep '^7003	' <<<"$u")"
check "list usage without --gpu runs no step on a job" not_called srun
g=$("$S" list usage --gpu 7002_3)
same "--gpu samples the GPUs of a running job" "4	0.50	4194304000" "$(cut -f12-14 <<<"$g")"
check "--gpu runs nvidia-smi in a step that overlaps the job" has "$(grep '^srun' "$STUB_LOG")" "srun --overlap --jobid=7010 --nodes=1"
same "list usage ID keeps that job" "7004" "$("$S" list usage 7004 | cut -f1)"
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[usage]\ncpu_low = ""\nmin_elapsed = 8000\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
same "an empty threshold turns its flag off; a short job gets no flag" "-	mem-low,mem-spike" \
  "$("$S" list usage 7001 7002_3 | cut -f15 | tr '\n' '\t' | sed 's/\t$//')"

# a project whose path holds \t or \\ lists the job that ran there, the one whose comment names it as its project and
# the one whose submit line does, as Slurm keeps it without job_comment
n=7100
for dir in 'p\tq' 'p\\q'; do
  mkdir "$SANDBOX/$dir" && cd "$SANDBOX/$dir"
  { row $n $n COMPLETED 300 4 1 00:00:10 4G "" "" "" "" "" "" cpu=4,mem=4G,node=1 "$(pwd -P)" "" "sbatch x.sh"
    row $((n + 1)) $((n + 1)) COMPLETED 300 4 1 00:00:10 4G "" "" "" "" "" "" cpu=4,mem=4G,node=1 /elsewhere "row=1,project=$(pwd -P)" "sbatch x.sh"
    row $((n + 2)) $((n + 2)) COMPLETED 300 4 1 00:00:10 4G "" "" "" "" "" "" cpu=4,mem=4G,node=1 /elsewhere "" "sbatch --comment=project=$(pwd -P) x.sh"
    row $((n + 3)) $((n + 3)) COMPLETED 300 4 1 00:00:10 4G "" "" "" "" "" "" cpu=4,mem=4G,node=1 /elsewhere "" "sbatch x.sh"; } | account
  same "list usage in $dir lists the jobs of this project by working folder, comment or submit line" "$n $((n + 1)) $((n + 2))" \
    "$("$S" list usage | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
  cd "$work"
  n=$((n + 10))
done
finish
