#!/usr/bin/env bash
# list settings, update and its completion, the names older callers run, and the hints for removed commands.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
printf '%s\n' 'JobId=1234 JobName=sweep UserId=alice(1) ArrayJobId=1234 ArrayTaskId=0-9%2 ArrayTaskThrottle=2 JobState=PENDING Reason=Priority Dependency=(null) Partition=gpu TimeLimit=12:00:00 MinMemoryNode=16G Command=/w/run.slurm data.csv WorkDir=/w' >"$STUBS/job.1234"
cat >"$SANDBOX/bin/scontrol" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "show job") cat "$STUBS/job.${@: -1}" 2>/dev/null; exit 0 ;;
  "show config") echo 'ClusterName = truba'; exit 0 ;;
esac
{ printf 'scontrol'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
if [ "$1" = update ]; then
  f=$STUBS/job.${2#JobId=}
  for kv in "${@:3}"; do
    grep -qx "${kv%%=*}" "$STUBS/applies" 2>/dev/null || [ ! -f "$STUBS/applies" ] || continue
    sed -i "s|${kv%%=*}=[^ ]*|$kv|" "$f"
  done
  [ ! -f "$STUBS/update.err" ] || cat "$STUBS/update.err" >&2
  exit "$(cat "$STUBS/update.rc" 2>/dev/null || echo 0)"
fi
EOF
chmod +x "$SANDBOX/bin/scontrol"

set_=$("$S" list settings 1234)
same "list settings prints each setting as ID KEY VALUE" "1234	Command	/w/run.slurm data.csv" "$(grep '	Command	' <<<"$set_")"
same "list settings keeps every key" 14 "$(wc -l <<<"$set_")"
same "list settings | update changes nothing" "" "$("$S" list settings 1234 | "$S" update)"
check "an unchanged setting reaches no scontrol update" not_called "scontrol update"
same "a time in another form is the same time" "" "$("$S" update 1234 TimeLimit=720 MinMemoryNode=16384)"
check "the same time reaches no scontrol update" not_called "scontrol update"
same "update -n prints what it would change" "1234	ArrayTaskThrottle	4" "$("$S" update -n 1234 ArrayTaskThrottle=4)"
check "update -n changes nothing" not_called "scontrol update"
same "update changes a setting and prints it" "1234	TimeLimit	13:00:00" "$("$S" update 1234 TimeLimit=13:00:00)"
check "update sends only what differs" has "$(grep '^scontrol update' "$STUB_LOG" | tail -1)" "scontrol update JobId=1234 TimeLimit=13:00:00"
"$S" update 1234 TimeLimit=13:00:00 ArrayTaskThrottle=3 >/dev/null
check "a setting typed beside one that changes is sent too, for a site that asks for it" \
  has "$(grep '^scontrol update' "$STUB_LOG" | tail -1)" "scontrol update JobId=1234 TimeLimit=13:00:00 ArrayTaskThrottle=3"
same "list settings | edit | update changes the edited setting" "1234	Partition	cpu" \
  "$("$S" list settings 1234 | sed 's/	Partition	gpu$/	Partition	cpu/' | "$S" update)"
check "and sends that alone" has "$(grep '^scontrol update' "$STUB_LOG" | tail -1)" "scontrol update JobId=1234 Partition=cpu"
printf 'JobId=1235 JobName=x SubmitLine=sbatch --wrap=case $I in\n0) echo ;;\nesac WorkDir=/w\nJobId=1236 JobName=y WorkDir=/other\n' >"$STUBS/job.1235"
same "a submit line of several lines ends no record, and the first record of an array is read" "/w" \
  "$("$S" list settings 1235 | awk -F'\t' '$2 == "WorkDir" { print $3 }')"
"$S" update 1234 Bogus=1 2>/dev/null && rc=0 || rc=$?
check "a key outside update.keys is a usage error" test "$rc" = 2
"$S" update </dev/null && rc=0 || rc=$?
check "update without input does nothing" test "$rc" = 0

printf 'ArrayTaskThrottle\n' >"$STUBS/applies"
echo 1 >"$STUBS/update.rc"
echo 'Invalid time limit specified' >"$STUBS/update.err"
same "a refused key fails while the applied one is printed" "1234	ArrayTaskThrottle	5" \
  "$("$S" update 1234 ArrayTaskThrottle=5 TimeLimit=14:00:00 2>/dev/null)"
"$S" update 1234 ArrayTaskThrottle=6 TimeLimit=14:00:00 >/dev/null 2>&1 && rc=0 || rc=$?
check "update fails when a key was not applied" test "$rc" = 1
out=$("$S" update 1234 ArrayTaskThrottle=7 2>/dev/null) && rc=0 || rc=$?
check "a complaint of scontrol about a key it applied is no failure" test "$rc" = 0 -a "$out" = "1234	ArrayTaskThrottle	7"
rm "$STUBS/applies" "$STUBS/update.rc" "$STUBS/update.err"

msg=$("$S" throttle 1234 3 2>&1 >/dev/null || true)
check "throttle names the key of update" has "$msg" "use: slurmctl update ID ArrayTaskThrottle=N"
"$S" cancel -j 1234 >/dev/null 2>&1 && rc=0 || rc=$?
check "a job id is an argument, never the value of an option" test "$rc" = 2
msg=$("$S" status 1234 2>&1 >/dev/null || true)
check "a removed command names its replacement" has "$msg" "use: slurmctl list jobs ID, list usage ID"
msg=$("$S" list 2>&1 >/dev/null || true)
check "list without a kind names the kinds" has "$msg" "give a kind: jobs, tasks"

printf '%s\n' 'gpu|up|3-00:00:00|1/1/0/2|1/1/0/2' 'cpu|up|1-00:00:00|1/1/0/2|1/1/0/2' >"$STUBS/sinfo.out"
"$S" list partitions >/dev/null
check "a dry run leaves the option table of the batch command uncached" test -z "$("$S" submit --dry-run -- true >/dev/null; "$S" complete -- submit --par)"
echo 4300 >"$STUBS/sbatch.out"
"$S" submit -- true >/dev/null
same "update completes a key" "Partition=" "$("$S" complete -- update 1234 Part)"
same "and its value from list partitions" "Partition=cpu Partition=gpu" "$("$S" complete -- update 1234 Partition= | sort | tr '\n' ' ' | sed 's/ $//')"
same "submit completes the options of the batch command" "--parsable --partition=" "$("$S" complete -- submit --par | tr '\n' ' ' | sed 's/ $//')"
same "submit completes the value of an option" "gpu" "$("$S" complete -- submit -p g)"
same "submit completes --option=value" "--partition=cpu" "$("$S" complete -- submit --partition=c)"
"$S" complete -- submit -p gpu run.slurm "" >/dev/null && rc=0 || rc=$?
check "after the script submit completes files" test "$rc" = 3

# values that read as one number are two values; times and sizes still compare as numbers
for twin in 6910e5404744:1234e5678901 100000000000:0001e0000011 012345678901:12345678901 1.0:1 +1:1; do
  one=${twin%%:*} two=${twin#*:}
  printf 'JobId=1240 JobName=x Comment=%s\n' "$one" >"$STUBS/job.1240"
  same "update -n 1240 Comment=$two changes the Comment $one" "1240	Comment	$two" "$("$S" update -n 1240 "Comment=$two")"
done

# a value that holds \t or \\ is that string
printf 'JobId=1241 JobName=x Comment=%s\n' 'x\ty' >"$STUBS/job.1241"
same "update -n 1241 Comment=x<tab>y changes the Comment x\\ty" '1241	Comment	x\ty' "$("$S" update -n 1241 "Comment=x"$'\t'"y")"
same "update -n 1241 Comment=x\\ty changes nothing" "" "$("$S" update -n 1241 'Comment=x\ty')"
printf 'JobId=1241 JobName=x Comment=%s\n' 'x\\' >"$STUBS/job.1241"
same "update -n 1241 Comment=x\\ changes the Comment x\\\\" '1241	Comment	x\\' "$("$S" update -n 1241 'Comment=x\')"
finish
