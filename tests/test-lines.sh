#!/usr/bin/env bash
# The lines of submit, cancel, update and resubmit. What slurmctl -v prints, pasted whole into sh, bash and fish from the same
# start, makes the same calls and files, and -n -v prints the same and changes nothing. -n alone prints what would change.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
fake_squeue
work=$(pwd -P)
today=$(date +%Y-%m-%d)
SHELLS=(); for s in sh bash fish; do ! command -v "$s" >/dev/null || SHELLS+=("$s"); done
mkdir -p "$SANDBOX/other place" bin
printf '#!/bin/bash\necho hi\n' | tee run.slurm >"$SANDBOX/other place/run.slurm"
# the programs that change something log the folder they are called in; the job 1007 is refused, and so is the name bad
for c in sbatch scancel scontrol; do
  cat >"$SANDBOX/bin/$c" <<EOF
#!/usr/bin/env bash
if [ "\$*" = --help ]; then cat "$ROOT/tests/sbatch-help.txt"; exit 0; fi
if [ "\$1" = show ]; then echo "JobId=\${*: -1} JobName=a TimeLimit=1:00:00 Comment=old"; exit 0; fi
{ printf '%s: $c' "\$PWD"; printf ' %q' "\$@"; echo; } >>"\$STUB_LOG"
[ $c != sbatch ] || echo 4242
case "\$*" in *JobId=1007* | *job-name=bad*) echo "refused" >&2; exit 1 ;; esac
EOF
done
table "$STUBS/squeue.db" JobArrayID ArrayJobID JobID State WorkDir
rows "$STUBS/squeue.db" "1001|1001|1001|RUNNING|$work" "1002_3|1002|1005|PENDING|$work"
table "$STUBS/sacct.db" JobID JobIDRaw State Submit WorkDir SubmitLine
rows "$STUBS/sacct.db" "2001|2001|FAILED|${today}T09:00:00|$SANDBOX/other place|sbatch --parsable -p gpu run.slurm 5" \
  "2002|2002|FAILED|${today}T09:00:00|$work|sbatch -J a --wrap=true"

# lines ARG...: the lines that slurmctl prints, headings and all
lines() { "$S" -v "$@" 2>&1 >/dev/null | grep -v '^slurmctl: '; }
# headings TEXT and commands TEXT: the headings of lines, and the lines without them, each joined by |
headings() { sed -n 's/^# //p' <<<"$1" | paste -sd'|'; }
commands() { sed -n 's/^  //p' <<<"$1" | paste -sd'|'; }
# begin: the state of before, and no call so far
begin() { rm -rf "$XDG_STATE_HOME" && mkdir "$XDG_STATE_HOME" && : >"$STUB_LOG"; }
# done_: the calls that change something, and what stands in the state folder
done_() { grep -E '^/.*: (sbatch|scancel|scontrol) ' "$STUB_LOG"; (cd "$XDG_STATE_HOME" && find . -mindepth 1 -printf '%P %y %m\n' | sort); }
# jobs: the ids that the calls name
jobs() { sed -n 's/.* JobId=\([0-9]*\) .*/\1/p' "$STUB_LOG" | paste -sd' '; }
# paste_ SHELL LINES: LINES as they stand in SHELL
paste_() { "$1" -c "$2" >/dev/null 2>&1 </dev/null; }
# honest NAME STDIN ARG...: the lines of slurmctl ARG with STDIN, in PRINTED: they do what the command did, and -n prints them and does nothing
honest() {
  local name=$1 input=$2 dry want s bad=
  shift 2
  begin
  dry=$(printf '%s' "$input" | lines -n "$@")
  [ -z "$(done_)" ] || bad+=" -n:$(done_)"
  begin
  PRINTED=$(printf '%s' "$input" | lines "$@")
  want=$(done_)
  [ "$dry" = "$PRINTED" ] || bad+=" -n prints: $dry"
  for s in "${SHELLS[@]}"; do
    begin
    paste_ "$s" "$PRINTED"
    [ "$(done_)" = "$want" ] || bad+=" $s: $(diff <(echo "$want") <(done_))"
  done
  same "$name" "" "$bad"
}
# verbs: the first word of each line of PRINTED
verbs() { commands "$PRINTED" | tr '|' '\n' | cut -d' ' -f1 | paste -sd' '; }

honest "submit of a command, which makes the folder of the day" "" submit -J 'a b' -- python x.py "it's" $'l1\nl2' 'c:\new' '$HOME'
same "is one line under its heading" "mkdir: submit python" "$(verbs): $(headings "$PRINTED")"
honest "submit of a script with arguments" "" submit -p gpu run.slurm data.csv 'a b'
honest "submit of lines on stdin" $'train --seed 1\nX=\'a b\'; echo "$X"\n' submit -p gpu
honest "submit of a program with a newline in its name" "" submit -- $'/x/a\nscancel 1001' b
same "its heading is one line" "submit a scancel 1001" "$(headings "$PRINTED")"
honest "submit with logs of its own makes no folder" "" submit -o out.txt --comment='row=r1,HF_HOME=/x' run.slurm
same "and prints one line" "sbatch: submit run.slurm" "$(verbs): $(headings "$PRINTED")"
honest "submit from another folder" "" -C "$SANDBOX/other place" submit -o x run.slurm
same "goes there first" "cd '$SANDBOX/other place'|sbatch" "$(commands "$PRINTED" | sed 's/|sbatch .*/|sbatch/')"
honest "cancel" "" cancel 1001 1002_3
same "cancels all in one line" "scancel 1001 1002_3: cancel jobs 1001 1002_3" "$(commands "$PRINTED"): $(headings "$PRINTED")"
honest "update of two jobs" "" update 1001 1002 TimeLimit=2:00:00 'Comment=a "b"'
same "changes each in a line of its own, all under one heading" \
  "scontrol update JobId=1001 TimeLimit=2:00:00 'Comment=a \"b\"'|scontrol update JobId=1002 TimeLimit=2:00:00 'Comment=a \"b\"': change TimeLimit, Comment" \
  "$(commands "$PRINTED"): $(headings "$PRINTED")"
honest "update of records on stdin" $'1001\tTimeLimit\t2:00:00\n1001\tComment\told\n1002\tComment\tnew\n' update
same "takes the changed ones alone" "scontrol update JobId=1001 TimeLimit=2:00:00|scontrol update JobId=1002 Comment=new" "$(commands "$PRINTED")"
honest "resubmit of a job of another folder and one of this" "" resubmit 2001 2002
same "goes to the folder of each" "cd mkdir cd mkdir: submit job 2001 again|submit job 2002 again" \
  "$(verbs): $(headings "$PRINTED")"

bad=0
for i in $(seq 1 12); do
  words=("$(head -c 18 /dev/urandom | LC_ALL=C tr -dc 'a-c \t\n\001\177\047"$\\&;|*?~#%{}()<>^!=-')" '\' "\\'" '\\' "-$i" "" $'\303\274\342\206\222' $'end\n')
  begin
  out=$(lines submit -- "${words[@]}")
  want=$(done_)
  for s in "${SHELLS[@]}"; do begin; paste_ "$s" "$out"; [ "$(done_)" = "$want" ] || { bad=1; printf '      %s %q\n' "$s" "${words[@]}"; }; done
done
check "12 lists of random words reach the job through each shell as they were" test "$bad" = 0

# on a terminal the lines are broken where they do not fit, which tests/look has, and run as they stand there
if command -v script >/dev/null; then
  for width in 40 80 120; do
    begin
    out=$(TERM=xterm NO_COLOR=1 script -qefc "stty cols $width; $S -v submit -J 'a b' -p gpu -- python x.py --seed 1 \"it's\" 2>&1 >/dev/null" /dev/null </dev/null | tr -d '\r')
    want=$(done_) bad=
    for s in "${SHELLS[@]}"; do begin; paste_ "$s" "$out"; [ "$(done_)" = "$want" ] || bad+=" $s"; done
    same "the lines on a terminal of $width columns do the same" " broken" "$bad $(! grep -q ' \\$' <<<"$out" || echo broken)"
  done
fi

# all lines are printed, and each of them whole
begin
same "twelve lines are printed" 12 "$(lines update $(seq 1001 1012) TimeLimit=2:00:00 | grep -c 'scontrol update')"
long=$(printf 'Q%.0s' $(seq 45000))
same "a line of 45000 characters is printed whole and runs" "45000 45000" \
  "$(lines submit -- true "it's $long" | grep -o 'QQ*' | wc -L) $(grep ': sbatch ' "$STUB_LOG" | grep -o 'QQ*' | wc -L)"

# passwords, and the settings
begin
hidden=("API_KEY=s3cret run" "x=1;HF_TOKEN='s3cret a' run" 'export PGPASSWORD="s3cret a"; run' 'run --token=s3cret https://me:s3cret@h/x')
for w in "${hidden[@]}"; do out+=$'\n'$(lines submit --export=ALL,HF_TOKEN=s3cret "--wrap=$w"); done
same "a password is printed as stars" "0 4 4" "$(grep -c s3cret <<<"$out") $(grep -c 'export=ALL,HF_TOKEN=\*\*\* .*=\*\*\*.* ' <<<"$out") $(grep -c 'HF_TOKEN=s3cret.*s3cret' "$STUB_LOG")"
same "and a number of tokens as it is" 1 "$(lines submit --export=MAX_TOKENS=5,TOKENIZERS_PARALLELISM=no,BYPASS=1 run.slurm | grep -c 'MAX_TOKENS=5,TOKENIZERS_PARALLELISM=no,BYPASS=1')"
begin
same "-n prints on stdout what would change" "1001|1001	TimeLimit	2:00:00|sbatch" \
  "$("$S" cancel -n 1001 2>/dev/null)|$("$S" -n update 1001 TimeLimit=2:00:00 2>/dev/null)|$("$S" submit --dry-run -o x run.slurm 2>/dev/null | cut -d' ' -f1)"
same "and nothing on standard error without -v" "" "$("$S" -n cancel 1001 2>&1 >/dev/null)"
same "nor does it change anything" "" "$(done_)"
finish
