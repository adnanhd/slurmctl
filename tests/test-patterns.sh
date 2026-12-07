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
printf '%s\n' "1002	RUNNING	gpu	b	2026-12-01T10:00:00	2026-12-01T10:01:00	0:10	node1	None	-	/w	/w/b.sh" >"$STUBS/squeue.out"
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

# list jobs escapes the command of a job the record file lacks
printf '%s\n' $'1003\tRUNNING\tgpu\tc\t2026-12-01T10:00:00\t2026-12-01T10:01:00\t0:10\tnode1\tNone\t-\t/w\t/w/c.sh \x01\r' >"$STUBS/squeue.out"
same "list jobs escapes a command's control bytes" '/w/c.sh \x01\r' "$("$S" list jobs --all | awk -F'\t' '$1 == 1003 { print $NF }')"

# a history file's JSON strings, with their escapes undone, become fields escaped as tierctl escapes them
mkdir -p "$HOME/.slurm/log"
P=$(cd "$SANDBOX/work" && pwd -P)
cat >"$HOME/.slurm/log/${P//\//-}.slurm.log" <<'EOF'
{"job_id":"8101","script":"wrap","branch":"x\u0001y","repo":"a\tb","out_path":"/o\nut ü \\ \"q\" \/","created":"2026-03-01T09:00:00+03:00"}
EOF
hist=$(cd "$P" && "$S" list history)
same "history: the branch x\\u0001y is x\\x01y" 'x\x01y' "$(cut -f7 <<<"$hist")"
same "history: the repo a\\tb is a tab" 'a\tb' "$(cut -f8 <<<"$hist")"
same "history: \\n \\u00fc \\\\ \\\" \\/ in a path come back as written" "$(reference $'/o\nut \xc3\xbc \\ "q" /')" "$(cut -f9 <<<"$hist")"
# a recorded output file pattern is a name with specifiers: its own text and the values filled in match as written
work=$(pwd -P)
printf '200\ttruba\t%s 10:00\t%s\t%s\t\t\t\t%s\t%s\t-\n' "$(date +%Y-%m-%d)" "$work" "$work" \
  "$work/run[1] *?(x)\\\\z-%u-%j.out" "$work/run[1] *?(x)\\\\z-%u-%j.out" | "$S" add jobs >/dev/null
echo "real of 200" >"$work/run[1] *?(x)\\z-a&b\\c-200.out"
echo "decoy of 200" >"$work/run1 QQ(x)z-a&bc-200.out"
same "cat finds the log the pattern names, globbing neither its text nor the user" "real of 200" \
  "$(USER='a&b\c' "$S" cat 200 2>&1)"
# recorded submit words read back as shq wrote them; any other text is refused, and nothing in it runs
printf '#!/bin/bash\necho hi\n' >run.slurm
{ printf '300\ttruba\t%s 10:00\t%s\t%s\t\t\t\t\t\t' "$(date +%Y-%m-%d)" "$work" "$work"; cat <<'END'
run.slurm -- 'a b' 'it'\\''s' '$HOME' 'x\\y' 'l\nm'
END
  printf '301\ttruba\t%s 10:00\t%s\t%s\t\t\t\t\t\t' "$(date +%Y-%m-%d)" "$work" "$work"; cat <<'END'
run.slurm $(touch${IFS}pwned) `touch pwned2`
END
} | "$S" add jobs >/dev/null
want=$(cat <<'END'
--array=1 run.slurm 'a b' 'it'\''s' '$HOME' 'x\y' 'l
m'
END
)
check "resubmit reads recorded words holding quotes, spaces, \$, a backslash and a newline" has "$("$S" resubmit -n 300_1 2>&1)" "$want"
"$S" resubmit -n 301_1 >/dev/null 2>&1 && rc=0 || rc=$?
check "resubmit refuses recorded words that are no quoted words" test "$rc" = 1
check "resubmit runs nothing the recorded words hold" test ! -e "$work/pwned" -a ! -e "$work/pwned2"
finish
