#!/usr/bin/env bash
# The bash, fish and zsh completions offer what slurmctl complete derives from the spec, and only that.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
ln -s "$S" "$SANDBOX/bin/slurmctl"

# bash_offer LINE: what the bash completion offers at the end of LINE
bash_offer() {
  bash --norc --noprofile -c '
    compopt() { :; }
    . "$1"
    COMP_LINE=$2 COMP_POINT=${#2}
    read -ra COMP_WORDS <<<"$COMP_LINE"
    [[ $COMP_LINE == *" " ]] && COMP_WORDS+=("")
    COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
    _slurmctl
    printf "%s\n" "${COMPREPLY[@]}"' _ "$ROOT/completions/slurmctl.bash" "$1" | sort | tr '\n' ' '
}
fish_offer() {
  fish -c 'source $argv[1]; complete -C $argv[2]' "$ROOT/completions/slurmctl.fish" "$1" </dev/null | cut -f1 | sort | tr '\n' ' '
}

verbs=$(awk -F'\t' '$1 == "cmd" { split($2, c, " "); print c[1] }' "$ROOT/lib/spec.tsv" | sort -u | tr '\n' ' ')
same "bash: the verbs of the spec" "$verbs" "$(bash_offer 'slurmctl ')"
same "bash: the kinds of list" "$(awk -F'\t' '$1 == "cmd" && $2 ~ /^list / { split($2, c, " "); print c[2] }' "$ROOT/lib/spec.tsv" | sort | tr '\n' ' ')" "$(bash_offer 'slurmctl list ')"
same "bash: the options of list jobs" "--all --since --state --verbose " "$(bash_offer 'slurmctl list jobs --')"
same "bash: the options of list nodes" "--partition --state --verbose " "$(bash_offer 'slurmctl list nodes --')"
same "bash: the state groups after --state" "active " "$(bash_offer 'slurmctl list jobs --state act')"
same "bash: global options before the verb" "--color=always --color=auto --color=never --dry-run --help --verbose --version -C -V -h -n -v " "$(bash_offer 'slurmctl -')"
check "bash: no Slurm command for verbs, kinds and options" test ! -s "$STUB_LOG"
same "bash: no job ids before a list jobs" " " "$(bash_offer 'slurmctl cancel ')"
today=$(date +%Y-%m-%d)
printf '%s\n' "1001@@PENDING@@gpu@@a@@${today}T10:00:00@@N/A@@0:00@@@@Priority@@/w@@1@@normal@@1:00@@(null)@@/w/a.sh" \
  "1002@@RUNNING@@gpu@@b@@${today}T10:00:00@@${today}T10:01:00@@0:10@@node1@@None@@/w@@1@@normal@@1:00@@(null)@@/w/b.sh" >"$STUBS/squeue.out"
"$S" list jobs --all >/dev/null
printf '%s\n' 'gpu|up|3-00:00:00|1/1/0/2|1/1/0/2' 'cpu|up|1-00:00:00|1/1/0/2|1/1/0/2' >"$STUBS/sinfo.out"
"$S" list partitions >/dev/null
: >"$STUB_LOG"
same "bash: cancel offers the ids of the last list jobs" "1001 1002 " "$(bash_offer 'slurmctl cancel ')"
same "bash: list nodes --partition offers the partitions of the last list partitions" "cpu gpu " "$(bash_offer 'slurmctl list nodes --partition ')"
start=$(date +%s%N)
bash_offer 'slurmctl update 1001 Partition=' >/dev/null
check "bash: a completion answers within a second" test $(($(date +%s%N) - start)) -lt 1000000000
check "bash: a completion reads the cache and calls no Slurm command" test ! -s "$STUB_LOG"
if command -v fish >/dev/null; then
  same "fish: the verbs of the spec" "$verbs" "$(fish_offer 'slurmctl ')"
  same "fish: the options of list jobs" "--all --since --state --verbose " "$(fish_offer 'slurmctl list jobs --')"
  same "fish: cancel offers the ids of the last list jobs" "1001 1002 " "$(fish_offer 'slurmctl cancel ')"
  same "fish: update offers the values of a key" "Partition=cpu Partition=gpu " "$(fish_offer 'slurmctl update 1001 Partition=')"
else
  echo "skip  fish: not installed"
fi
finish
