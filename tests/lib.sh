# Shared helpers for the tests in this directory.  Sourced, never run.
#
# sandbox: a throwaway directory holding HOME, the XDG directories and a
# bin/ of stub Slurm commands placed first on PATH.  A stub only records
# its name and argv in $STUB_LOG and prints nothing, so no real squeue,
# sacct, sbatch or scancel can be reached, and a test can check that none
# was called at all.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0

sandbox() {
  SANDBOX="$(mktemp -d)"
  trap 'rm -rf "$SANDBOX"' EXIT
  export HOME="$SANDBOX/home"
  export XDG_CONFIG_HOME="$SANDBOX/config" XDG_DATA_HOME="$SANDBOX/data"
  export XDG_CACHE_HOME="$SANDBOX/cache" XDG_STATE_HOME="$SANDBOX/state"
  export XDG_RUNTIME_DIR="$SANDBOX/run" XDG_DATA_DIRS="$SANDBOX/data:/usr/share"
  export STUB_LOG="$SANDBOX/stub.log"
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" \
           "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR" "$SANDBOX/bin" "$SANDBOX/work"
  : > "$STUB_LOG"
  local s
  for s in squeue sacct scontrol sinfo sbatch scancel sreport sacctmgr srun \
           rclone systemctl; do
    printf '#!/bin/sh\necho "%s $*" >> "$STUB_LOG"\n' "$s" > "$SANDBOX/bin/$s"
    chmod +x "$SANDBOX/bin/$s"
  done
  export PATH="$SANDBOX/bin:/usr/bin:/bin"
  unset SLURMCTL_LOG_DIR SLURMCTL_JOBID
  cd "$SANDBOX/work"
}

ok()   { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }

# check NAME COND...: pass when the command COND... succeeds
check() { local n=$1; shift; if "$@"; then ok "$n"; else fail "$n"; fi; }

has()     { [[ " $1 " == *" $2 "* ]]; }      # has "words" word
has_all() { local w ws=$1; shift; for w; do has "$ws" "$w" || return 1; done; }
has_none(){ local w ws=$1; shift; for w; do has "$ws" "$w" && return 1; done; return 0; }
no_stub_called() { [ ! -s "$STUB_LOG" ]; }

finish() { [ "$FAILS" -eq 0 ] || { printf '%d failed\n' "$FAILS"; exit 1; }; }
