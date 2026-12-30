#!/usr/bin/env bash
# The lines of the lists, of watch and of cat: with -v each is a whole pipeline that stands on standard error under a heading, and
# pasted into sh, bash and fish gives the table that stands below it. The settings echo, color and echo_colors and the option --color.
# test-lines.sh has the lines of the commands that change something.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
today=$(date +%Y-%m-%d)
CONF=$XDG_CONFIG_HOME/slurmctl/config.toml
SHELLS=(); for s in sh bash fish; do ! command -v "$s" >/dev/null || SHELLS+=("$s"); done
mkdir -p "${CONF%/*}"
table "$STUBS/sacct.db" JobID JobIDRaw State Partition JobName Submit Start End Elapsed NodeList WorkDir AllocCPUS ElapsedRaw NNodes TotalCPU ReqMem MaxRSS AllocTRES SubmitLine
rows "$STUBS/sacct.db" "1001|1001|FAILED|gpu|a b|${today}T09:00:00|${today}T09:01:00|${today}T09:31:00|00:30:00|n1|$work|4|1800|1|01:00:00|8G||cpu=4,mem=8G,node=1|sbatch -J a --wrap=true" \
  "1001.batch|1001.batch|FAILED||batch||${today}T09:01:00|${today}T09:31:00|00:30:00|n1||4|1800|1|01:00:00||3G||" \
  "1002|1002|RUNNING|gpu|it's|${today}T09:00:00|${today}T09:01:00|Unknown|00:30:00|n1|$work|4|1800|1|00:00:00|8G||cpu=4,gres/gpu=1,mem=8G,node=1|sbatch -J b --wrap=true"
table "$STUBS/squeue.db" ArrayJobID JobArrayID JobID State Partition Name TimeUsed NodeList WorkDir STDOUT
rows "$STUBS/squeue.db" "1002|1002|1002|RUNNING|gpu|it's|0:30|n1|$work|$work/log.%j"
echo hello >slurm-1001.out; echo running >log.1002
echo 4242 >"$STUBS/sbatch.out"
printf '1002.batch|cpu=00:10:00|fs/disk=10|2G|1G\n' >"$STUBS/sstat.out"
printf 'gpu*|up|1-00:00:00|1/2/0/3|4/60/0/64\nn1|gpu*|mixed|none\n' >"$STUBS/sinfo.out"
echo '0: 0, 95, 1000' >"$STUBS/srun.out"
cat >"$SANDBOX/bin/scontrol" <<'E'
#!/usr/bin/env bash
case $* in
  *'show node'*) echo 'NodeName=n1 CPUAlloc=4 CPUTot=64 AvailableFeatures=(null) Gres=gpu:h100:4 RealMemory=512000 AllocMem=8000 CfgTRES=cpu=64,mem=500G,gres/gpu=4 AllocTRES=cpu=4,gres/gpu=1' ;;
  *'show job'*) echo "JobId=${*: -1} JobName=a b TimeLimit=1:00:00 Comment=c:\\new" ;;
  *'show partition'*) echo 'PartitionName=gpu AllowGroups=ALL AllowAccounts=ALL AllowQos=ALL QoS=N/A MaxTime=1-00:00:00 MaxNodes=UNLIMITED MaxCPUsPerNode=UNLIMITED TRESBillingWeights=CPU=1.0' ;;
  *'show config'*) echo 'AccountingStorageEnforce = associations,limits' ;;
esac
E
cat >"$SANDBOX/bin/sacctmgr" <<'E'
#!/usr/bin/env bash
case $* in *format=qos) echo normal ;; *format=account,cluster) echo 'acc|cl' ;; *format=account,partition,qos) echo 'acc||normal' ;; *'show qos'*) echo 'normal|10||cpu=100||4||' ;; esac
E

# lines ARG...: what slurmctl prints on standard error, and seen ARG... the same with -v
lines() { "$S" "$@" 2>&1 >/dev/null </dev/null; }
seen() { lines -v "$@"; }
# tty COMMAND: its output on a terminal of 100 columns
tty() { TERM=xterm-256color script -qefc "stty cols 100; $1" /dev/null </dev/null | tr -d '\r'; }
plain() { sed 's/\x1b\[[0-9;]*m//g'; }
ESC=$'\e['

same "a list prints its records alone" "" "$(lines list jobs)"
same "-v and --verbose, before the command or after it, print the lines too" "$(printf '%s\n' "$(seen list qos)" "$(seen list qos)" "$(seen list qos)")" \
  "$(lines --verbose list qos; lines list qos -v; lines list qos --verbose)"

# each list and cat, as a pipe has it: its line gives the records of the program and makes the same calls
for a in "list jobs" "list jobs --all --state failed,running" "list tasks" "list tasks 1002 1001" "list settings" "list settings 1001 1002" "list usage" \
  "list usage --gpu 1002" "list nodes" "list nodes n1 --state mix" "list partitions" "list qos" "list accounts" "list allocation" "list logs" "list logs 1001" "cat 1001" "cat 1001 1002"; do
  : >"$STUB_LOG"
  want=$("$S" -v $a 2>"$SANDBOX/lines" </dev/null) && rc=0 || rc=$?
  calls=$(grep -v -- '--helpformat' "$STUB_LOG") bad=
  [ -n "$want" ] && [ "$rc" = 0 ] || bad+=" no answer: $rc"
  for s in "${SHELLS[@]}"; do
    : >"$STUB_LOG"
    # the lines that find ids print them, and the last one or those of cat print the answer
    [ "$("$s" "$SANDBOX/lines" 2>/dev/null </dev/null | tail -n "$(wc -l <<<"$want")")" = "$want" ] || bad+=" $s"
    [ "$(sort "$STUB_LOG")" = "$(sort <<<"$calls")" ] || bad+=" calls of $s: $(diff <(sort <<<"$calls") <(sort "$STUB_LOG"))"
  done
  same "the lines of $a give its records in ${SHELLS[*]}" "" "$bad"
done
: >"$STUB_LOG"
same "a command that changes something has no line for what it only reads" "# change TimeLimit|  scontrol update JobId=1001 TimeLimit=2:00:00" "$(seen update 1001 TimeLimit=2:00:00 | paste -sd'|')"

# the line does not reach a caller that reads the program's standard error, and the program not the descriptor
printf '#!/usr/bin/env bash\ncase $1 in show) echo "JobId=1001 TimeLimit=1:00:00" ;; update) ls /proc/self/fd | wc -l >"$STUBS/fds"; echo "refused" >&2; exit 1 ;; esac\n' >"$SANDBOX/bin/scontrol"
same "a message that quotes a program's error holds no command line" "slurmctl: 1001: scontrol: refused" "$(seen update 1001 TimeLimit=2:00:00 | grep '^slurmctl')"
always=$(cat "$STUBS/fds")
lines update 1001 TimeLimit=2:00:00 >/dev/null
same "a program gets no descriptor of slurmctl" "$(cat "$STUBS/fds")" "$always"

printf 'echo = "always"\n' >"$CONF"
same "echo = always prints them without -v" "$(seen list accounts)" "$(lines list accounts)"
same "--help prints no line" "" "$(lines list jobs --help)"
same "--version prints no line" "" "$(lines --version)"
same "completion prints no line" "" "$(lines complete -- cancel '')"

# the colours
same "--color=always colours the lines, which stay the same without the colours" "$(lines cancel 1001)" "$(lines --color=always cancel 1001 | plain)"
check "the heading green and bold" has "$(lines --color=always list accounts)" "${ESC}1;32m# list the accounts of alice${ESC}0m"
check "the program bold" has "$(lines --color=always list accounts)" "${ESC}1msacctmgr${ESC}0m"
printf 'echo = "always"\ncolor = "always"\n[echo_colors]\nheading = "4"\nprogram = ""\n' >"$CONF"
out=$(lines list accounts)
check "echo_colors sets a colour" has "$out" "${ESC}4m# list the accounts of alice${ESC}0m"
check "and an empty one leaves the word plain" has "$out" $'\n  sacctmgr '
same "--color=never comes before the setting color" "$(lines cancel 1001 | plain)" "$(lines --color=never cancel 1001)"
out=$("$S" --color=nevr list jobs 2>&1) && rc=0 || rc=$?
same "a misspelt WHEN is a usage error that names the closest" "2 slurmctl: --color: color: not always, auto or never: nevr; did you mean never?" "$rc $out"
printf 'color = "always"\n' >"$CONF"
check "--color=always colours the states of records in a pipe too, their tabs kept" has "$("$S" list jobs --state failed)" "	${ESC}31mFAILED${ESC}0m	"

# on a terminal the lines are coloured and broken at its width, and the table of the list stands below; script(1) gives one
rm "$CONF"
if command -v script >/dev/null; then
  unset NO_COLOR
  same "a table stands alone on a terminal too" "ACCOUNT CLUSTER|acc cl" "$(tty "$S list accounts" | tr -s ' ' | paste -sd'|')"
  out=$(tty "$S -v list accounts")
  printf 'echo = "auto"\n' >"$CONF"
  same "but for echo = auto, which prints what -v prints there" "$out" "$(tty "$S list accounts")"
  same "and nothing where standard error is no terminal" "" "$(lines list accounts)"
  rm "$CONF"
  check "the heading is coloured on a terminal" has "$out" "${ESC}1;32m# list the accounts of alice${ESC}0m"
  out=$(tty "$S -v cat 1001")
  same "NO_COLOR takes the colours and leaves the lines" "$(plain <<<"$out")" "$(NO_COLOR=1 tty "$S -v cat 1001")"
  same "so does TERM=dumb" "$(plain <<<"$out")" "$(tty "env TERM=dumb $S -v cat 1001")"
  out=$(tty "$S -v list jobs")
  check "the states of a table are coloured" has "$out" "${ESC}31mFAILED${ESC}0m"
  same "and the pasted lines colour them so" "$(grep "${ESC}3[0-9]m[A-Z]" <<<"$out")" "$(sh -c "$(plain <<<"$out" | sed '/^ID /,$d')" 2>&1 </dev/null | grep "${ESC}3[0-9]m[A-Z]")"
  same "NO_COLOR leaves a table without them" 0 "$(NO_COLOR=1 tty "$S -v list jobs" | grep -cF "$ESC")"
  for a in "list jobs" "list tasks" "list settings" "list nodes" "list partitions" "list logs" "list accounts"; do
    out=$(tty "$S -v $a" | plain) bad=
    # what stands on the screen, less the table that ends it, gives that table again
    n=$("$S" $a 2>/dev/null </dev/null | wc -l) table_=
    table_=$(tail -n $((n + 1)) <<<"$out")
    for s in "${SHELLS[@]}"; do
      [ "$("$s" -c "$(head -n -$((n + 1)) <<<"$out")" 2>/dev/null </dev/null | plain | tail -n $((n + 1)))" = "$table_" ] || bad+=" $s"
    done
    same "the screen of $a above its table, pasted, gives the table" "" "$bad"
  done
  # a table stands under its header, whatever HEADED the caller has exported
  mapfile -t out < <(HEADED=1 NO_COLOR=1 tty "$S list config")
  same "the first line of a table names its columns" "KEY VALUE ORIGIN" "$(tr -s ' ' <<<"${out[0]}")"
  head=${out[0]%%ORIGIN*} line=${out[1]%%/*}
  same "the columns of its lines stand below the names" "${#head}" "${#line}"
fi
finish
