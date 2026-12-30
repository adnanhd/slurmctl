#!/usr/bin/env bash
# A typo is an error naming the closest valid spelling: exit 2 for a setting, option, value or key, exit 1 for an id
# or name that matches nothing, while the other ids still act.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
printf 'ClusterName = truba\n' >"$STUBS/scontrol.out"
printf '%s\n' 'gpu|up|3-00:00:00|1/1/0/2|1/1/0/2' 'cpu|up|1-00:00:00|1/1/0/2|1/1/0/2' >"$STUBS/sinfo.out"
cat >"$SANDBOX/bin/scontrol" <<'EOF'
#!/usr/bin/env bash
{ printf 'scontrol'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case "$1 $2" in
  "show job") cat "$STUBS/job.${@: -1}" 2>/dev/null ;;
  "show node") printf '%s\n' 'NodeName=kolyoz1 CPUAlloc=0 CPUTot=64 RealMemory=1000 AllocMem=0 State=IDLE' \
    'NodeName=kolyoz2 CPUAlloc=0 CPUTot=64 RealMemory=1000 AllocMem=0 State=IDLE' 'NodeName=kolyoz10 CPUAlloc=0 CPUTot=64 RealMemory=1000 AllocMem=0 State=IDLE' ;;
  "show config") echo 'ClusterName = truba' ;;
  "show partition") echo 'PartitionName=gpu AllowGroups=ALL AllowAccounts=ALL AllowQos=ALL QoS=N/A' ;;
esac
EOF
cat >"$SANDBOX/bin/sinfo" <<'EOF'
#!/usr/bin/env bash
{ printf 'sinfo'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in
  *" -s "*) cat "$STUBS/sinfo.out" ;;
  *) printf '%s\n' 'kolyoz1|gpu*|idle|none' 'kolyoz2|gpu*|idle|none' 'kolyoz10|gpu*|idle|none' ;;
esac
EOF
cat >"$SANDBOX/bin/sacctmgr" <<'EOF'
#!/usr/bin/env bash
{ printf 'sacctmgr'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in
  *" format=qos "*) echo 'normal,long' ;;
  *" format=account "*) echo 'romer' ;;
  *" format=account,cluster "*) echo 'romer|truba' ;;
  *" format=account,partition,qos "*) echo 'romer||normal' ;;
  *" show qos "*) printf '%s\n' 'normal|0||||||' 'long|0||||||' ;;
esac
EOF
cat >"$SANDBOX/bin/squeue" <<'EOF'
#!/usr/bin/env bash
{ printf 'squeue'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in *" %i %F "*) printf '%s\n' '1001 1001' '1002_3 1002'; case " $* " in *" -a "*) echo '1005 1005' ;; esac ;; esac
EOF
chmod +x "$SANDBOX/bin/"*
echo 4242 >"$STUBS/sbatch.out"
printf '%s\n' 'JobId=1234 JobName=a JobState=PENDING Partition=gpu TimeLimit=12:00:00 ArrayTaskThrottle=0' >"$STUBS/job.1234"
# run COMMAND...: RC, the exit status of COMMAND, and ERR, its standard error
run() { RC=0; ERR=$("$@" 2>&1 >/dev/null) || RC=$?; }

# (a) the settings files
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
conf=$XDG_CONFIG_HOME/slurmctl/config.toml
printf '[watch]\nsecond = 6\n' >"$conf"
run "$S" list config
check "a misspelt setting is a usage error" test "$RC" = 2
check "naming the setting and the closest one" has "$ERR" "watch.second: no such setting; did you mean watch.seconds?"
printf '[watch]\nseconds = six\n' >"$conf"
run "$S" list config
check "a word for a number is a usage error" test "$RC" = 2
printf '[update.values]\nPartiton = "partitions"\n' >"$conf"
run "$S" list config
check "a key of update.values outside update.keys is a usage error" test "$RC" = 2
check "naming the closest key" has "$ERR" "Partiton is not in update.keys; did you mean Partition?"
printf '[submit.values]\nqos = "qoss"\n' >"$conf"
run "$S" list config
check "a list that does not exist is a usage error" test "$RC" = 2
check "naming the closest list" has "$ERR" "no list qoss; did you mean qos?"
for bad in 'echo = "alwys"|not always, auto or never: alwys; did you mean always?' 'color = "nevr"|did you mean never?' \
  'echo_programs = "squeue"|echo_programs: no such setting' 'echo_lines = 10|echo_lines: no such setting' 'echo = "on"|not always, auto or never: on' 'echo_colors.program = "bold"|not a colour such as 1: bold' 'echo_colors.headng = "1"|no such setting; did you mean echo_colors.heading?'; do
  printf '%s\n' "${bad%%|*}" >"$conf"
  run "$S" list config
  same "the setting ${bad%%|*} is a usage error that says what it takes" "2 yes" "$RC $(has "$ERR" "${bad#*|}" && echo yes || echo "$ERR")"
done
rm "$conf"

# (b) values, options, commands and kinds
"$S" list partitions >/dev/null
"$S" list nodes >/dev/null
"$S" list qos >/dev/null
"$S" list accounts >/dev/null
: >"$STUB_LOG"
run "$S" -n submit -p gpu -- true
check "submit -p takes a partition that list partitions printed" test "$RC" = 0
check "and reads it from the cache" not_called sinfo
run "$S" submit -p gpuu -- true
check "submit -p with a partition that does not exist is a usage error" test "$RC" = 2
check "naming the closest partition" has "$ERR" "submit: no gpuu in list partitions; did you mean gpu?"
check "and submits nothing" not_called sbatch
run "$S" submit --nodelist='kolyoz[1-2],kolyoz9' -- true
check "a node of a host list that does not exist is a usage error" test "$RC" = 2
check "naming the node" has "$ERR" "no kolyoz9 in list nodes"
run "$S" -n submit -w 'kolyoz[1-2,10]' -- true
check "a host list of nodes that exist passes" test "$RC" = 0
run "$S" submit --qos=nromal -- true
check "a QOS that does not exist is a usage error" test "$RC" = 2
check "naming the closest QOS" has "$ERR" "did you mean normal?"
run "$S" submit -A romre -- true
check "an account that does not exist is a usage error" test "$RC" = 2
run "$S" submit --partiton=gpu -- true
check "a misspelt option of the batch command is a usage error" test "$RC" = 2
check "naming the closest option" has "$ERR" "unknown option --partiton; did you mean --partition?"
run "$S" list nodes --partition gpuu
check "list nodes --partition with a partition that does not exist is a usage error" test "$RC" = 2
run "$S" list nodes --state idel
check "list nodes --state with a state that does not exist is a usage error" test "$RC" = 2
check "naming the closest state" has "$ERR" "no state idel; did you mean idle?"
run "$S" list jobs --state RUNING
check "list jobs --state with a misspelt state is a usage error" test "$RC" = 2
check "naming the closest job state" has "$ERR" "no state RUNING; did you mean RUNNING?"
run "$S" list jobs --stat failed
check "a misspelt option is a usage error" test "$RC" = 2
check "naming the closest option of the command" has "$ERR" "unknown option --stat; did you mean --state?"
run "$S" lsit jobs
check "a misspelt command is a usage error" test "$RC" = 2
check "naming the closest command" has "$ERR" "lsit: no such command; did you mean list?"
run "$S" list job
check "a misspelt kind is a usage error" test "$RC" = 2
check "naming the closest kind" has "$ERR" "list: no kind job; did you mean jobs?"
out=$("$S" list nodes kolyoz1 kolyoz99 2>/dev/null) && r=0 || r=$?
check "a node name that matches nothing fails while the others are listed" test "$r" = 1 -a "$(cut -f1 <<<"$out")" = kolyoz1
run "$S" list nodes kolyoz99
check "naming the closest node" has "$ERR" "no node kolyoz99; did you mean kolyoz1?"
run "$S" list allocation romre
check "an account that matches nothing fails" test "$RC" = 1
check "naming the closest account" has "$ERR" "no account romre; did you mean romer?"

# (c) job ids
: >"$STUB_LOG"
out=$("$S" cancel 1001 1009 2>/dev/null) && r=0 || r=$?
check "cancel of an id the queue lacks fails while the others are cancelled" test "$r" = 1 -a "$out" = 1001
check "only the queued id reaches scancel" has "$(grep '^scancel' "$STUB_LOG")" "scancel 1001"
run "$S" cancel 1009
check "naming the closest queued id" has "$ERR" "cancel: no queued job 1009; did you mean 1001?"
run "$S" -n cancel 1005
check "a job of a hidden partition, which squeue prints with -a alone, passes" test "$RC" = 0
run "$S" -n cancel 1002_3
check "a task of a queued array passes" test "$RC" = 0
out=$("$S" list settings 1234 9999 2>/dev/null) && r=0 || r=$?
check "list settings of an id scontrol lacks fails while the others are listed" test "$r" = 1 -a "$(cut -f1 <<<"$out" | sort -u)" = 1234
run "$S" update 9999 TimeLimit=1:00:00
check "update of a job scontrol lacks fails" test "$RC" = 1
check "naming the job" has "$ERR" "update: no job 9999"
run "$S" resubmit 9999
check "resubmit of a job the record file lacks fails" test "$RC" = 1
run "$S" cat 9999
check "cat of a job without logs fails" test "$RC" = 1
run "$S" list logs 9999
check "list logs of a job without logs fails" test "$RC" = 1
run "$S" list jobs 9999
check "list jobs of an id nothing holds fails" test "$RC" = 1
run "$S" list jobs --state failed
check "a filter that leaves nothing is an empty answer" test "$RC" = 0

# (d) keys of update
: >"$STUB_LOG"
run "$S" update 1234 TimeLimt=2:00
check "a misspelt key of update is a usage error" test "$RC" = 2
check "naming the closest key" has "$ERR" "TimeLimt is not in update.keys; did you mean TimeLimit?"
check "the key is checked before scontrol runs" not_called scontrol
same "a key in other case is the key" "1234	TimeLimit	13:00:00" "$("$S" update 1234 timelimit=13:00:00)"
run "$S" update 1234 Partition=gpuu
check "a partition that does not exist is a usage error of update" test "$RC" = 2
"$S" list settings 1234 >/dev/null
run "$S" update < <(printf '1234\tTimeLimt\t2:00\n')
check "a misspelt key in records on stdin is a usage error" test "$RC" = 2
check "naming the closest key there too" has "$ERR" "no key TimeLimt; did you mean TimeLimit?"
run "$S" update < <("$S" list settings 1234)
check "a key list settings shows passes on stdin" test "$RC" = 0
run "$S" 'list\\' jobs
check "a command whose name holds \\\\ is no command" has "$ERR" 'list\\: no such command'
finish
