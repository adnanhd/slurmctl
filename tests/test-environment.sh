#!/usr/bin/env bash
# The variables of a job: submit and resubmit give the batch command each one as the shell that called slurmctl has it,
# also one with a name that slurmctl uses for itself.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
fake_sacct
cat >"$SANDBOX/bin/sbatch" <<EOF
#!/bin/sh
if [ "\$*" = --help ]; then cat "$ROOT/tests/sbatch-help.txt"; exit 0; fi
cat "/proc/\$\$/environ" >"\$STUBS/job.env"
echo 4242
EOF
printf '#!/bin/bash\necho hi\n' >run.slurm
table "$STUBS/sacct.db" JobID JobIDRaw State WorkDir Comment SubmitLine
rows "$STUBS/sacct.db" "7|7|FAILED|$PWD||sbatch --parsable run.slurm"

# each name that slurmctl sets, less those that it is called with
mapfile -t names < <(cat "$S" "$ROOT"/lib/*.sh | grep -v '^ *#' |
  grep -oE '(^|[[:space:];(])[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=|(local|read|for|mapfile)( -[A-Za-z]+)*( [A-Za-z_][A-Za-z0-9_]*)+' |
  sed -E 's/^(local|read|for|mapfile) //; s/(\[.*|\+)?=$//' | tr -s ' \t;(' '\n' | grep -E '^[A-Za-z_]' |
  grep -vxE 'HOME|PATH|(OLD)?PWD|SHLVL|USER|LC_ALL|IFS|_|in|(SLURMCTL|SDMR|XDG|SLURM)_.*' | sort -u)
check "the names that slurmctl uses are found" test "${#names[@]}" -gt 150
for n in DRY ECHO CONFIG_DIR ARGS VALUE cmd line id; do
  check "$n is one of them" grep -qxF "$n" <(printf '%s\n' "${names[@]}")
done
mine=(); for n in "${names[@]}"; do mine+=("$n=mine"); done
# lost: the variables of mine that the job lacks or has with another value
lost() { printf '%s\n' "${mine[@]}" | grep -vxFf <(tr '\0' '\n' <"$STUBS/job.env") | tr '\n' ' '; }

same "submit prints the id of the job" 4242 "$(env "${mine[@]}" "$S" submit run.slurm)"
same "the job has each variable as the shell that submits it" "" "$(lost)"
rm "$STUBS/job.env"
env "${mine[@]}" "$S" submit -- true >/dev/null
same "and so has the job of -- CMD" "" "$(lost)"
rm "$STUBS/job.env"
env "${mine[@]}" "$S" resubmit 7 >/dev/null
same "and one that is submitted again" "" "$(lost)"
DRY=$'a b\n\'c\'' "$S" submit run.slurm >/dev/null
check "a value with a blank, a newline and quotes too" grep -qxF $'DRY=a b\001\'c\'' <(tr '\n\0' '\001\n' <"$STUBS/job.env")
echo 'export MINE=other' >"$SANDBOX/rc"
module() { :; }
export -f module
MINE=mine BASH_ENV=$SANDBOX/rc "$S" submit run.slurm >/dev/null
same "BASH_ENV changes none of them, and a function stays" "1 1 1" \
  "$(for w in MINE=mine "BASH_ENV=$SANDBOX/rc" 'BASH_FUNC_module%%=() {  :'; do tr '\0' '\n' <"$STUBS/job.env" | grep -cxF -- "$w"; done | paste -sd' ')"
finish
