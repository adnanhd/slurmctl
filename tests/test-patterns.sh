#!/usr/bin/env bash
# A typed word is matched as written, never as a pattern.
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

finish
