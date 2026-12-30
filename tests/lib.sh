# Helpers of the tests in this folder; sourced, never run.
#
# sandbox: a temporary folder under $TMPDIR holding HOME, the XDG folders, a work folder and bin/ with a stub for
# every Slurm command, first on PATH. A stub given only --help prints tests/<name>-help.txt when it exists, given only
# --helpformat $STUBS/<name>.helpformat; else it appends its name and its arguments, quoted as printf %q quotes them,
# to $STUB_LOG, prints $STUBS/<name>.out when that file exists, and exits with the number in $STUBS/<name>.rc, 0
# without it; a test replaces a stub with its own script where it needs more, as fake_sacct and fake_squeue do.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$ROOT/slurmctl
FAILS=0

sandbox() {
  SANDBOX=$(mktemp -d)
  trap 'rm -rf "$SANDBOX"' EXIT
  export HOME=$SANDBOX/home XDG_CONFIG_HOME=$SANDBOX/config XDG_DATA_HOME=$SANDBOX/data
  export XDG_STATE_HOME=$SANDBOX/state XDG_CACHE_HOME=$SANDBOX/cache XDG_RUNTIME_DIR=$SANDBOX/run
  export STUBS=$SANDBOX/stubs STUB_LOG=$SANDBOX/stub.log USER=alice NO_COLOR= LC_ALL=C
  unset SLURMCTL_CONFIG_DIR SLURMCTL_DATA_DIR SLURMCTL_STATE_DIR SLURMCTL_CACHE_DIR SDMR_CACHE_HOME SLURM_JOB_ID
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR" "$STUBS" \
    "$SANDBOX/bin" "$SANDBOX/work"
  : >"$STUB_LOG"
  local c
  for c in sbatch scancel scontrol squeue sacct sstat sinfo sacctmgr sshare srun lfs nvidia-smi; do stub "$c"; done
  export PATH=$SANDBOX/bin:$PATH
  cd "$SANDBOX/work"
}

# stub NAME: the default stub described above
stub() {
  cat >"$SANDBOX/bin/$1" <<EOF
#!/usr/bin/env bash
if [ "\$*" = --help ] && [ -f "$ROOT/tests/$1-help.txt" ]; then cat "$ROOT/tests/$1-help.txt"; exit 0; fi
if [ "\$*" = --helpformat ]; then cat "\$STUBS/$1.helpformat" 2>/dev/null; exit 0; fi
{ printf '%s' "$1"; [ \$# -eq 0 ] || printf ' %q' "\$@"; echo; } >>"\$STUB_LOG"
[ ! -f "\$STUBS/$1.out" ] || cat "\$STUBS/$1.out"
exit \$(cat "\$STUBS/$1.rc" 2>/dev/null || echo 0)
EOF
  chmod +x "$SANDBOX/bin/$1"
}

# fake_sacct: a sacct that answers from $STUBS/sacct.db, a line of field names, then a line per job, task or step,
# fields separated by tabs, the tabs past the last field part of it: the fields -o names, joined by --delimiter, of
# the jobs -j names (a number as a number, that of an array or, as JobIDRaw, of one task), allocations only with -X, a
# byte \036 in a field as a newline; it logs its call as a stub does
fake_sacct() {
  cat >"$SANDBOX/bin/sacct" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = --helpformat ]; then cat "$STUBS/sacct.helpformat" 2>/dev/null; exit 0; fi
{ printf 'sacct'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
fields= jobs= delim='|' alloc= state=
while [ $# -gt 0 ]; do
  case $1 in -o) fields=$2; shift ;; -j) jobs=$2; shift ;; -s) state=$2; shift ;; --delimiter=*) delim=${1#*=} ;; -X) alloc=1 ;; esac
  shift
done
[ -f "$STUBS/sacct.db" ] || exit 0
FIELDS=$fields JOBS=$jobs DELIM=$delim ALLOC=$alloc STATE=$state awk -F'\t' '
  NR == 1 { for (i = 1; i <= NF; i++) col[$i] = i; nc = NF; nj = split(ENVIRON["JOBS"], want, ","); next }
  { id = $col["JobID"]; if (ENVIRON["ALLOC"] != "" && id ~ /\./) next
    if (ENVIRON["STATE"] != "" && $col["State"] != ENVIRON["STATE"]) next
    if (nj) {
      j = id; sub(/[_.].*/, "", j); r = ("JobIDRaw" in col) ? $col["JobIDRaw"] : j; sub(/[_.].*/, "", r); ok = 0
      for (i = 1; i <= nj; i++) if (j ~ /^[0-9]+$/ && want[i] ~ /^[0-9]+$/ && (j + 0 == want[i] + 0 || r + 0 == want[i] + 0)) ok = 1
      if (!ok) next
    }
    for (i = 1; i < nc; i++) v[i] = $i
    v[nc] = $nc; for (i = nc + 1; i <= NF; i++) v[nc] = v[nc] "\t" $i
    n = split(ENVIRON["FIELDS"], f, ","); out = ""
    for (i = 1; i <= n; i++) { s = (f[i] in col) ? v[col[f[i]]] : ""; gsub(/\036/, "\n", s); out = out (i > 1 ? ENVIRON["DELIM"] : "") s }
    print out }' "$STUBS/sacct.db"
exit $(cat "$STUBS/sacct.rc" 2>/dev/null || echo 0)
EOF
  chmod +x "$SANDBOX/bin/sacct"
}

# fake_squeue: a squeue that answers from $STUBS/squeue.db, a line of field names, then a line per job or task: the %
# fields of -o, and the fields of -O, each with its suffix; ArrayTaskID is N/A, Comment and STDERR (null) where the db
# has none; it logs its call as a stub does
fake_squeue() {
  cat >"$SANDBOX/bin/squeue" <<'EOF'
#!/usr/bin/env bash
{ printf 'squeue'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
fmt= long=
state=
while [ $# -gt 0 ]; do case $1 in -o) fmt=$2; shift ;; -O) long=$2; shift ;; -t) state=$2; shift ;; esac; shift; done
[ ! -f "$STUBS/squeue.db" ] || FMT=$fmt LONG=$long STATE=$state awk -F'\t' '
  function val(name) { return (name in col && $col[name] != "") ? $col[name] : name == "ArrayTaskID" ? "N/A" : name ~ /^(Comment|STDERR)$/ ? "(null)" : "" }
  BEGIN { n = split("F:ArrayJobID K:ArrayTaskID T:State P:Partition j:Name V:SubmitTime S:StartTime M:TimeUsed N:NodeList r:Reason Z:WorkDir o:Command k:Comment i:JobArrayID A:JobID C:CPUs q:QOS l:TimeLimit", m, " ")
          for (i = 1; i <= n; i++) { split(m[i], kv, ":"); letter[kv[1]] = kv[2] } }
  NR == 1 { for (i = 1; i <= NF; i++) col[$i] = i; next }
  ENVIRON["STATE"] != "" && $col["State"] != ENVIRON["STATE"] { next }
  { out = ""
    if (ENVIRON["LONG"] != "") {
      n = split(ENVIRON["LONG"], f, ",")
      for (i = 1; i <= n; i++) { k = index(f[i], ":"); out = out val(k ? substr(f[i], 1, k - 1) : f[i]) (k ? substr(f[i], k + 1) : " ") }
    } else {
      s = ENVIRON["FMT"]
      while (s != "") {
        if (match(s, /^%[.0-9]*[A-Za-z]/)) { out = out val(letter[substr(s, RLENGTH, 1)]); s = substr(s, RLENGTH + 1) }
        else { out = out substr(s, 1, 1); s = substr(s, 2) }
      }
    }
    print out }' "$STUBS/squeue.db"
exit $(cat "$STUBS/squeue.rc" 2>/dev/null || echo 0)
EOF
  chmod +x "$SANDBOX/bin/squeue"
}

# table FILE FIELD...: a table of fake_sacct or fake_squeue, the fields its header
table() { local f=$1; shift; (IFS=$'\t'; printf '%s\n' "$*") >"$f"; }
# rows FILE ROW...: each row, its fields separated by |, appended to the table FILE
rows() { local f=$1 r; shift; for r; do printf '%s\n' "${r//|/$'\t'}" >>"$f"; done; }

ok() { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }
# check NAME COMMAND...: passes when COMMAND succeeds
check() { local n=$1; shift; if "$@"; then ok "$n"; else fail "$n"; fi; }
# same NAME EXPECTED ACTUAL: passes when the two strings are equal, else shows both
same() {
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1"; diff <(printf '%s\n' "$2") <(printf '%s\n' "$3") | sed 's/^/      /'; fi
}
has() { [[ $1 == *"$2"* ]]; }
called() { grep -q "^$1" "$STUB_LOG"; }
not_called() { ! grep -q "^$1" "$STUB_LOG"; }
# tree_sum DIR: one line per file under DIR with its checksum, to compare a tree before and after a command
tree_sum() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0r md5sum); }
finish() { [ "$FAILS" -eq 0 ] || { printf '%d failed\n' "$FAILS"; exit 1; }; }
