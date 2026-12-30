#!/usr/bin/env bash
# The command line of each program that slurmctl runs, on standard error before it: as a shell takes it, once for a loop,
# and by the settings echo, echo_programs, color and colors and the option --color.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
today=$(date +%Y-%m-%d)
CONF=$XDG_CONFIG_HOME/slurmctl/config.toml
mkdir -p "${CONF%/*}"
table "$STUBS/sacct.db" JobID JobIDRaw State Submit WorkDir SubmitLine
rows "$STUBS/sacct.db" "1001|1001|FAILED|${today}T09:00:00|$work|sbatch -J a --wrap=true"
table "$STUBS/squeue.db" JobArrayID ArrayJobID JobID State WorkDir
rows "$STUBS/squeue.db" "1002|1002|1002|RUNNING|$work"
echo 4242 >"$STUBS/sbatch.out"
echo 'JobId=1001 JobName=a TimeLimit=1:00:00' >"$STUBS/scontrol.out"
# lines ARG...: what slurmctl prints on standard error
lines() { "$S" "$@" 2>&1 >/dev/null </dev/null; }

same "auto prints nothing where standard error is no terminal" "" "$(lines list jobs)"
echo 'echo = "always"' >"$CONF"
: >"$STUB_LOG"
out=$(lines list jobs)
same "always prints one line for each program, the program first" "squeue sacct" "$(cut -d' ' -f1 <<<"$out" | paste -sd' ')"
calls=$(cat "$STUB_LOG")
: >"$STUB_LOG"
bash -c "$out" >/dev/null
same "the lines pasted into bash run the same commands" "$calls" "$(cat "$STUB_LOG")"
if command -v fish >/dev/null; then
  : >"$STUB_LOG"
  fish -c "$out" >/dev/null
  same "and into fish" "$calls" "$(cat "$STUB_LOG")"
fi
out=$(lines submit -J 'a b' -- python x.py "it's" $'l1\nl2')
same "a line stays one line, its words quoted only where they need it" "1 yes" \
  "$(wc -l <<<"$out") $(has "$out" "sbatch --parsable --comment=project=$work --output=" && has "$out" " '--job-name=a b' " && echo yes)"
: >"$STUB_LOG"
"$S" submit -J 'a b' -- python x.py "it's" $'l1\nl2' >/dev/null 2>&1
calls=$(cat "$STUB_LOG")
: >"$STUB_LOG"
bash -c "$out" >/dev/null
same "and does the same" "$calls" "$(cat "$STUB_LOG")"
same "a dry run starts nothing and prints no line" "" "$(lines -n submit -- true)"

out=$(lines list settings 1001 1002 1003)
same "a command for many jobs is one line with their number" "scontrol show job -o ID # 3 times" "$out"
same "and so is a change of many jobs" "scontrol show job -o ID # 2 times|scontrol update JobId=ID TimeLimit=2:00:00 # 2 times" \
  "$(lines update 1001 1002 TimeLimit=2:00:00 | paste -sd'|')"
same "a single one stands with its id" "scontrol show job -o 1001|scontrol update JobId=1001 TimeLimit=2:00:00" \
  "$(lines update 1001 TimeLimit=2:00:00 | paste -sd'|')"
for i in $(seq 1 12); do rows "$STUBS/sacct.db" "$((2000 + i))|$((2000 + i))|FAILED|${today}T09:00:00|$work|sbatch -J a --wrap=true"; done
out=$(lines resubmit $(seq 2001 2012))
same "twelve jobs sent again: eight lines and the rest as a number" "8 sbatch # 4 times more" "$(grep -c '^sbatch --' <<<"$out") $(tail -1 <<<"$out")"

# the line does not reach a caller that reads the program's standard error, and the program not the descriptor
printf '#!/usr/bin/env bash\ncase $1 in show) cat "$STUBS/scontrol.out" ;; update) ls /proc/self/fd | wc -l >"$STUBS/fds"; echo "refused" >&2; exit 1 ;; esac\n' >"$SANDBOX/bin/scontrol"
out=$(lines update 1001 TimeLimit=2:00:00 | grep '^slurmctl')
same "a message that quotes a program's error holds no command line" "slurmctl: 1001: scontrol: refused" "$out"
always=$(cat "$STUBS/fds")
printf 'echo = "never"\n' >"$CONF"
lines update 1001 TimeLimit=2:00:00 >/dev/null
same "a program gets no descriptor of slurmctl" "$(cat "$STUBS/fds")" "$always"
same "never prints none" "" "$(lines list jobs)"

printf 'echo = "always"\necho_programs = "sacct"\n' >"$CONF"
same "echo_programs names the programs shown" "sacct" "$(lines list jobs | cut -d' ' -f1 | paste -sd' ')"
printf 'echo = "always"\n' >"$CONF"
same "--help prints no line" "" "$(lines list jobs --help)"
same "--version prints no line" "" "$(lines --version)"
same "completion prints no line" "" "$(lines complete -- cancel '')"

dim=$'\e[2m' plain=$'\e[0m'
same "--color=always dims a line" "$dim$(lines list accounts)$plain" "$(lines --color=always list accounts)"
printf 'echo = "always"\ncolor = "always"\ncolors = "command=1;34"\n' >"$CONF"
same "colors sets the style" $'\e[1;34m'"sacctmgr -n -P show assoc user=alice format=account,cluster$plain" "$(lines list accounts)"
same "--color=never comes before the setting color" "sacctmgr -n -P show assoc user=alice format=account,cluster" "$(lines --color=never list accounts)"
out=$("$S" --color=nevr list jobs 2>&1) && rc=0 || rc=$?
same "a misspelt WHEN is a usage error that names the closest" "2 slurmctl: --color: color: not always, auto or never: nevr; did you mean never?" "$rc $out"
printf 'color = "always"\n' >"$CONF"
check "--color=always colours the states of records in a pipe too, their tabs kept" has "$("$S" list jobs --state failed)" "	"$'\e[31mFAILED\e[0m	'

# on a terminal auto prints the lines, dim; script(1) gives one
rm "$CONF"
if command -v script >/dev/null; then
  tty() { TERM=xterm script -qefc "$1" /dev/null </dev/null | tr -d '\r'; }
  out=$(env -u NO_COLOR TERM=xterm bash -c "$(declare -f tty); tty '$S list accounts'")
  same "auto prints a dim line on a terminal" "${dim}sacctmgr -n -P show assoc user=alice format=account,cluster$plain" "$out"
  same "NO_COLOR makes it plain" "sacctmgr -n -P show assoc user=alice format=account,cluster" "$(NO_COLOR=1 tty "$S list accounts")"
  # and a table stands under its header, whatever HEADED the caller has exported
  mapfile -t out < <(HEADED=1 NO_COLOR=1 tty "$S list config")
  same "the first line of a table names its columns" "KEY VALUE ORIGIN" "$(tr -s ' ' <<<"${out[0]}")"
  head=${out[0]%%ORIGIN*} line=${out[1]%%/*}
  same "the columns of its lines stand below the names" "${#head}" "${#line}"
fi
finish
