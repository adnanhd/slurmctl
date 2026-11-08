#!/usr/bin/env bash
# slurmctl --help exits 0 for the tool and every subcommand, without
# reaching any Slurm command; usage takes --unit UNIT as well as --unit=UNIT.
# slurmctl runs inside a sandbox (lib.sh) with stub Slurm commands only.
set -u
source "$(dirname "$0")/lib.sh"
sandbox
S="$ROOT/slurmctl"

check "slurmctl --help exits 0" bash -c '"$1" --help >/dev/null 2>&1' _ "$S"
check "slurmctl help exits 0" bash -c '"$1" help >/dev/null 2>&1' _ "$S"
for f in "$ROOT"/libexec/slurmctl/*.sh; do
  sub=$(basename "$f" .sh)
  [ "$sub" = help ] && continue
  check "slurmctl $sub --help exits 0" bash -c '"$1" "$2" --help >/dev/null 2>&1' _ "$S" "$sub"
done
check "no Slurm command ran for --help" no_stub_called

overview=$("$S" help 2>&1 | sed "s/\x1b\[[0-9;]*m//g")
check "help lists no history --state, which nothing parses" has_none "$overview" "--state"
check "help gives history --script its NAME" bash -c '[[ $1 == *"--script NAME"* ]]' _ "$overview"
check "help says --array goes to sbatch" bash -c '[[ $1 == *"--array=RANGE           sbatch"* ]]' _ "$overview"

out=$("$S" usage --all --unit minutes 2>&1); rc=$?
check "usage --unit minutes is accepted" test "$rc" -eq 0
check "usage --unit minutes reports minutes" has "$out" minutes,
out=$("$S" usage --all --unit=seconds 2>&1)
check "usage --unit=seconds still works" has "$out" seconds,
"$S" usage --all --unit >/dev/null 2>&1; rc=$?
check "usage --unit without a value is refused" test "$rc" -ne 0
check "usage only called the stub sreport" bash -c '! grep -qv "^sreport " "$1"' _ "$STUB_LOG"
finish
