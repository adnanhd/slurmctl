#!/usr/bin/env bash
# Logs in day folders, the packer and its month images, the leftovers of the older layout and its history files.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
L=$XDG_STATE_HOME/slurmctl/logs
today=$(date +%Y-%m-%d) m0=$(date +%Y-%m)
m1=$(date -d "$(date +%Y-%m-15) -1 month" +%Y-%m) m2=$(date -d "$(date +%Y-%m-15) -2 months" +%Y-%m)
mkdir -p "$L/$m2-03" "$L/$m1-20" "$L/$today"
echo "out of 1001" >"$L/$m2-03/1001.out"
echo "err of 1001" >"$L/$m2-03/1001.err"
for f in 1002_1.out 1002_1.err 1002_2.out 1002.gpu.tsv; do echo "$f" >"$L/$m1-20/$f"; done
echo running >"$L/$today/1003.out"
echo ended >"$L/$today/1004.out"
printf '1003 %sT10:00:00\n' "$today" >"$STUBS/squeue.out"

out=$("$S" list logs)
same "list logs prints each plain log" 8 "$(grep -c '	plain	' <<<"$out")"
same "list logs ID keeps the logs of that job" "1002.gpu.tsv 1002_1.err 1002_1.out 1002_2.out" "$("$S" list logs 1002 | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
same "list logs ID_TASK keeps the logs of that task" "1002_1.err 1002_1.out" "$("$S" list logs 1002_1 | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
same "cat prints a plain log" "err of 1001" "$("$S" cat 1001.err)"

before=$(tree_sum "$L")
cmd=$("$S" list logs --plain | "$S" pack logs -n)
check "pack logs -n outside a job prints the packer job" has "$cmd" "--dependency=singleton"
check "the packer job runs pack logs with the job ids" has "$cmd" "pack logs 1001 1002 1003 1004"
check "pack logs -n submits nothing" not_called sbatch
same "pack logs -n changes no file" "$before" "$(tree_sum "$L")"
echo 77 >"$STUBS/sbatch.out"
same "pack logs outside a job prints the packer's job id" 77 "$("$S" list logs --plain | "$S" pack logs)"
check "the packer job is a singleton named by pack.name" grep -q -- '--job-name=slurmctl-pack --dependency=singleton' "$STUB_LOG"
same "pack logs outside a job packs nothing itself" "$before" "$(tree_sum "$L" | grep -v -e ' \./'"$today"'/77\.' -e ' \./\.days\.lock$')"

export SLURM_JOB_ID=9
plan=$("$S" pack logs -n 1001 1002 1003 1004)
same "pack logs -n in a job prints the logs and their images" 7 "$(wc -l <<<"$plan")"
check "pack logs -n in a job leaves out a queued job" test "$(grep -c '^1003' <<<"$plan")" = 0
same "pack logs -n in a job changes no file" "$before" "$(tree_sum "$L" | grep -v -e ' \./'"$today"'/77\.' -e ' \./\.days\.lock$')"
packed=$("$S" pack logs 1001 1002 1003 1004 2>/dev/null)
same "pack logs prints each packed log and its image" "$plan" "$packed"
check "an image per month" test -f "$L/$m2.sqfs" -a -f "$L/$m1.sqfs" -a -f "$L/$m0.sqfs"
check "packed logs leave their day folder" test ! -e "$L/$m1-20/1002_1.out"
check "an emptied day folder goes" test ! -d "$L/$m1-20"
check "a queued job keeps its log" test -f "$L/$today/1003.out"
check "no stage or recovery files stay" test ! -e "$L/.stage"
same "list logs shows packed logs" 7 "$("$S" list logs | grep -c '	packed	')"
same "cat extracts a packed log" "1002_1.err" "$("$S" cat 1002_1.err)"
same "cat of a job prints each of its logs" "out of 1001" "$("$S" cat 1001.out 2>/dev/null)"
echo later >"$L/$today/1005.out"
"$S" pack logs 1005 >/dev/null 2>&1
same "packing again appends to the month image" "1004.out 1005.out" "$("$S" list logs | awk -F'\t' '$2 == "packed" && $5 ~ /'"$m0"'.sqfs/ { print $1 }' | sort | tr '\n' ' ' | sed 's/ $//')"
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[logs]\nkeep_months = 2\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
echo more >"$L/$today/1006.out"
"$S" pack logs 1006 >/dev/null 2>&1
check "keep_months deletes the older images whole" test ! -e "$L/$m2.sqfs" -a -e "$L/$m1.sqfs"
printf '[logs]\nkeep_logs = 3\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
echo last >"$L/$today/1007.out"
"$S" pack logs 1007 >/dev/null 2>&1
check "keep_logs deletes the oldest images and keeps the newest" test ! -e "$L/$m1.sqfs" -a -e "$L/$m0.sqfs"
rm "$XDG_CONFIG_HOME/slurmctl/config.toml"
unset SLURM_JOB_ID

# the older layout: logs, GPU samples and wrappers in two folders, and a history file per project
work=$(pwd -P)
key=${work//\//-}
mkdir -p "$HOME/.slurm/log"
touch "$HOME/.slurm/12.out" "$HOME/.slurm/12_3.err" "$HOME/.slurm/notes.txt"
touch "$HOME/.slurm/log/12_3_gpu.csv" "$HOME/.slurm/log/.slurmctl_gpu_wrapper_77.sh"
cat >"$HOME/.slurm/log/$key.slurm.log" <<EOF
{"job_id":"5001","script":"$work/run.slurm","args":"--array=0-3 -p gpu","repo":"git@host:a/b.git","commit":"abc123","branch":"main","created":"2026-02-28T14:30:00+03:00","out_path":"$HOME/.slurm/log/%A_%a.out","err_path":"$HOME/.slurm/log/%A_%a.err","state":"PENDING"}
{"depends_on":"5001","job_id":"5002","script":"wrap","args":"--wrap=python a.py --x \\"q\\"","repo":"","commit":"","branch":"","created":"2026-03-01T09:00:00+03:00","out_path":"o","err_path":"e","state":"COMPLETED"}
EOF
printf 'ClusterName = truba\n' >"$STUBS/scontrol.out"
left=$("$S" list leftovers)
same "list leftovers prints the files of the older layout with their kind" \
  "log log history wrapper gpu" "$(cut -f2 <<<"$left" | tr '\n' ' ' | sed 's/ $//')"
check "list leftovers leaves out other files" test "$(grep -c notes.txt <<<"$left")" = 0
before=$(tree_sum "$HOME")
"$S" list leftovers | "$S" remove leftovers -n >/dev/null 2>&1
same "remove leftovers -n removes nothing" "$before" "$(tree_sum "$HOME")"
"$S" remove leftovers "$HOME/.slurm/notes.txt" 2>/dev/null && rc=0 || rc=$?
check "remove leftovers refuses a path list leftovers does not print" test "$rc" = 1 -a -f "$HOME/.slurm/notes.txt"
"$S" list leftovers | "$S" remove leftovers >/dev/null 2>&1 && rc=0 || rc=$?
check "remove leftovers keeps a history file whose jobs are not recorded" test "$rc" = 1 -a -f "$HOME/.slurm/log/$key.slurm.log"
check "remove leftovers removes the others" test ! -e "$HOME/.slurm/12.out" -a ! -e "$HOME/.slurm/log/.slurmctl_gpu_wrapper_77.sh"

hist=$("$S" list history)
same "list history reads each job of a history file" "5001 5002" "$(cut -f1 <<<"$hist" | tr '\n' ' ' | sed 's/ $//')"
same "a history job becomes a record with its project and commit" \
  "5001	truba	2026-02-28 14:30	$work	$work	abc123	main	git@host:a/b.git	$HOME/.slurm/log/%A_%a.out	$HOME/.slurm/log/%A_%a.err	$work/run.slurm --array=0-3 -p gpu" \
  "$(head -1 <<<"$hist")"
before=$(tree_sum "$XDG_STATE_HOME")
"$S" list history | "$S" add jobs -n >/dev/null
same "add jobs -n writes nothing" "$before" "$(tree_sum "$XDG_STATE_HOME")"
same "add jobs prints the records it adds" "$hist" "$("$S" list history | "$S" add jobs)"
same "the record file holds a header and the records" 3 "$(wc -l <"$XDG_STATE_HOME/slurmctl/.jobs.tsv")"
same "adding the same records again adds nothing" "" "$("$S" list history | "$S" add jobs)"
printf 'not a record\n' | "$S" add jobs 2>/dev/null && rc=0 || rc=$?
check "add jobs refuses a line that is not a record" test "$rc" = 1
"$S" add jobs </dev/null >/dev/null && rc=0 || rc=$?
check "add jobs without input does nothing" test "$rc" = 0
"$S" remove leftovers "$HOME/.slurm/log/$key.slurm.log" >/dev/null 2>&1
check "a history file goes once its jobs are recorded" test ! -e "$HOME/.slurm/log/$key.slurm.log"

# ids that read as one number are two ids: a log named 100, and a job 100 whose log name holds no job id
echo "bare 100" >"$L/$today/100"
printf '100\ttruba\t%s 10:00\t%s\t%s\t\t\t\t%s\t%s\t-\n' "$today" "$work" "$work" "$work/custom.log" "$work/custom.log" |
  "$S" add jobs >/dev/null
echo "custom of 100" >"$work/custom.log"
same "list logs 100 keeps the log named 100" 100 "$("$S" list logs 100 | cut -f1)"
same "cat 100 prints the log of job 100" "custom of 100" "$("$S" cat 100)"
for id in 0100 1e2 100.0 +100; do
  "$S" list logs "$id" >/dev/null 2>&1 && rc=0 || rc=$?
  check "list logs $id finds no log of 100" test "$rc" = 1
  out=$("$S" cat "$id" 2>/dev/null) && rc=0 || rc=$?
  check "cat $id prints no log of 100" test "$rc" = 1 -a -z "$out"
done

# a log whose name holds \t or \\ is found by that name
for name in 'a\tb' 'a\\b'; do
  echo "log $name" >"$L/$today/$name.out"
  same "list logs $name finds its log" "$name.out" "$("$S" list logs "$name" | cut -f1)"
  same "cat $name.out prints it" "log $name" "$("$S" cat "$name.out" 2>/dev/null)"
done

# a logs folder whose path holds \t or \\ stays one field of each record that names it
for dir in 'l\tz' 'l\\z'; do
  L2=$SANDBOX/$dir
  mkdir -p "$L2/$today" && echo x >"$L2/$today/2001.out"
  printf '[logs]\ndir = "%s"\n' "$L2" >"$XDG_CONFIG_HOME/slurmctl/config.toml"
  same "pack logs -n in a job under $dir names the image" "2001.out	$L2/$m0.sqfs" "$(SLURM_JOB_ID=9 "$S" pack logs -n 2001)"
  SLURM_JOB_ID=9 "$S" pack logs 2001 >/dev/null 2>&1
  same "list logs under $dir names the image of a packed log" "2001.out	packed	$L2/$m0.sqfs:$today/2001.out" \
    "$("$S" list logs 2001 | cut -f1,2,5)"
done
rm "$XDG_CONFIG_HOME/slurmctl/config.toml"

# a record file under a folder whose path holds \t or \\ is read back
for dir in 's\tt' 's\\t'; do
  rec=$(printf '9001\ttruba\t2026-12-01 10:00\t/p\t/p\t\t\t\t-\t-\t-')
  XDG_STATE_HOME=$SANDBOX/$dir "$S" add jobs <<<"$rec" >/dev/null
  same "add jobs under $dir adds a job once" "" "$(XDG_STATE_HOME=$SANDBOX/$dir "$S" add jobs <<<"$rec")"
done

# a history file of a project whose path holds \t or \\ names that project
for dir in 'h\tq' 'h\\q'; do
  mkdir "$SANDBOX/$dir" && P=$(cd "$SANDBOX/$dir" && pwd -P)
  printf '{"job_id":"8001","script":"wrap","created":"2026-03-01T09:00:00+03:00"}\n' >"$HOME/.slurm/log/${P//\//-}.slurm.log"
  same "list history in $dir names the project" "$(sed 's/\\/\\\\/g' <<<"$P")" "$(cd "$P" && "$S" list history | cut -f4)"
  rm "$HOME/.slurm/log/${P//\//-}.slurm.log"
done

# every string survives a record and its unescaping
SLURMCTL_HOME=$ROOT
. "$ROOT/lib/core.sh"
bad=0
for i in $(seq 1 60); do
  v=$(head -c 40 /dev/urandom | tr -d '\0' | LC_ALL=C tr '\200-\377' 'a-z' | head -c $((i % 40 + 1)))
  v+=$'\t\\x\n\r\\t'$i
  r=$(record "$v" x)
  [ "$(awk -F'\t' '{ print NF }' <<<"$r")" = 2 ] || bad=1
  [ "$(tsv_unesc "${r%	x}")" = "$v" ] || bad=1
done
check "60 random values survive record and tsv_unesc" test "$bad" = 0
finish
