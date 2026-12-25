#!/usr/bin/env bash
# A typed word is matched as written, never as a pattern; a record field is escaped as tierctl escapes one.
set -u
. "$(dirname "$0")/lib.sh"
sandbox

# words that hold a regex or glob character, the sed delimiter, a backslash, a tab and a newline
WORDS=('l.st' 'li*st' 'l/st' 'l[st' 'l\\st' $'l\tst' $'l\nst')
for v in "${WORDS[@]}"; do
  q=$(printf %q "$v")
  out=$("$S" complete -- "$v" '' 2>&1)
  same "complete: $q is no verb, so it has no kinds" "" "$out"
  out=$("$S" "$v" jobs 2>&1)
  rc=$?
  check "$q jobs: exit 2" test "$rc" = 2
  check "$q jobs: no such command" has "$out" "no such command"
  check "$q jobs: no awk error" test "${out#*awk:}" = "$out"
done

# a typed state is a word: no glob of the file names here, and no pattern
echo "1002@@RUNNING@@gpu@@b@@2026-12-01T10:00:00@@2026-12-01T10:01:00@@0:10@@node1@@None@@/w@@1@@normal@@1:00@@(null)@@/w/b.sh" >"$STUBS/squeue.out"
touch "$SANDBOX/work/RUNNING"
for v in 'RUN*' 'RUN.*' 'R[U]NNING' 'RUN/' 'RUN\\' $'RUN\tNING' $'RUN\nNING'; do
  q=$(printf %q "$v")
  out=$("$S" list jobs --all --state "$v" 2>&1)
  rc=$?
  check "list jobs --state $q: exit 2" test "$rc" = 2
  check "list jobs --state $q: no state $q" has "$out" "no state $v"
done
rm "$SANDBOX/work/RUNNING"

# tierctl's escape: \\ \t \n \r, and \xNN for each other control byte and each byte of no UTF-8 character
reference() {
  python3 -c '
import sys
out = []
for ch in sys.argv[1].encode("utf-8", "surrogateescape").decode("utf-8", "surrogateescape"):
    o = ord(ch)
    if 0xDC80 <= o <= 0xDCFF: out.append("\\x%02x" % (o - 0xDC00))
    elif ch in "\\\t\n\r": out.append({"\\": "\\\\", "\t": "\\t", "\n": "\\n", "\r": "\\r"}[ch])
    elif o < 0x20 or o == 0x7F: out.append("\\x%02x" % o)
    else: out.append(ch)
sys.stdout.write("".join(out))' "$1"
}
VALUES=('a.b*c/d[e' 'a\\b' $'a\tb' $'a\nb' $'a\rb' $'a\x01b\x7f' $'\xc2\x85' $'\xc3\xbc' $'a\xffb' $'\xe2\x82' $'\xe2\x82\xac' \
  $'\xed\xa0\x80' $'\xc0\x80' $'\xf4\x90\x80\x80' $'\xf0\x9f\x98\x80')
SLURMCTL_HOME=$ROOT
. "$ROOT/lib/core.sh"
for locale in C C.UTF-8; do
  for v in "${VALUES[@]}"; do
    q=$(printf %q "$v")
    same "LC_ALL=$locale record: $q as tierctl escapes it" "$(reference "$v")	x" "$(LC_ALL=$locale record "$v" x)"
    same "LC_ALL=$locale tsv_unesc undoes it: $q" "$q" "$(printf %q "$(LC_ALL=$locale tsv_unesc "$(LC_ALL=$locale tsv_esc "$v")")")"
  done
done

# list jobs escapes the command of a job, as the queue holds it
fake_squeue
table "$STUBS/squeue.db" JobArrayID ArrayJobID State WorkDir Command
rows "$STUBS/squeue.db" $'1003|1003|RUNNING|/w|/w/c.sh \x01\r'
same "list jobs escapes a command's control bytes" '/w/c.sh \x01\r' "$("$S" list jobs --all | awk -F'\t' '$1 == 1003 { print $12 }')"

# an output file pattern is a name with specifiers: its own text and the values filled in match as written, a
# field only Slurm fills in as any text
fake_sacct
work=$(pwd -P)
printf 'StdErr StdOut\n' >"$STUBS/sacct.helpformat"
table "$STUBS/sacct.db" JobID JobIDRaw State End JobName WorkDir StdOut SubmitLine
rows "$STUBS/sacct.db" "200|200|COMPLETED|$(date +%Y-%m-%d)T10:00:00|j|$work|$work/run[1] *?(x)\\z-%u-%s-%j.out|sbatch x.sh"
echo "real of 200" >"$work/run[1] *?(x)\\z-a&b\\c-batch-200.out"
echo "decoy of 200" >"$work/run1 QQ(x)z-a&bc-batch-200.out"
same "cat finds the log the pattern names, globbing neither its text nor the user" "real of 200" \
  "$(USER='a&b\c' "$S" cat 200 2>&1)"
rm "$STUBS/sacct.helpformat"

# the words of a submit line read back as shq wrote them; any other job text goes as it is, and nothing in a submit
# line runs here
printf '#!/bin/bash\necho hi\n' >run.slurm
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[logs]\ngpu_seconds = ""\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
table "$STUBS/sacct.db" JobID State WorkDir Comment SubmitLine
printf '%s\t%s\t%s\t\t%s\n' 300_1 FAILED "$work" "sbatch --array=0-1 --wrap=exec run.slurm 'a b' 'it'\''s' '\$HOME' 'x\\y' 'l"$'\036'"m'" \
  301_1 FAILED "$work" 'sbatch --array=0-1 --wrap=exec run.slurm $(touch${IFS}pwned) `touch pwned2`' \
  302 FAILED "$work" 'sbatch run.slurm $(touch${IFS}pwned3) `touch pwned4`' >>"$STUBS/sacct.db"
want=$(cat <<'END'
--array=1 --job-name=run.slurm '--wrap=exec run.slurm '\''a b'\'' '\''it'\''\'\'''\''s'\'' '\''$HOME'\'' '\''x\y'\'' '\''l
m'\'''
END
)
check "resubmit reads the words of a submit line holding quotes, spaces, \$, a backslash and a newline" has "$("$S" resubmit -n 300_1 2>&1)" "$want"
check "resubmit sends job text that is no quoted words as it is" \
  has "$("$S" resubmit -n 301_1 2>&1)" "'--wrap=exec run.slurm \$(touch\${IFS}pwned) \`touch pwned2\`'"
check "and the words after a script as words" has "$("$S" resubmit -n 302 2>&1)" "run.slurm '\$(touch\${IFS}pwned3)' '\`touch' 'pwned4\`'"
check "resubmit runs nothing a submit line holds" test ! -e "$work/pwned" -a ! -e "$work/pwned2" -a ! -e "$work/pwned3" -a ! -e "$work/pwned4"
finish
