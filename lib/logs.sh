# logs.sh: the logs of jobs where Slurm says they are, and the other files of the day folders that submit sends logs to.

logs_dir() { path_of logs.dir; }

# log_filter ID...: the records on stdin that belong to a job, task or stream id, all with no ids
log_filter() {
  [ $# -gt 0 ] || { cat; return; }
  IDS="$*" awk -F'\t' '
    BEGIN { n = split(ENVIRON["IDS"], a, " ") }
    { for (i = 1; i <= n; i++) if ($1 "" == a[i] "" || index($1, a[i] ".") == 1 || (a[i] ~ /^[0-9]+$/ && index($1, a[i] "_") == 1)) { print; next } }'
}

# day_logs: NAME SIZE MODIFIED PATH for each file of the day folders
day_logs() {
  local L
  L=$(logs_dir)
  [ ! -d "$L" ] || find "$L" -mindepth 2 -maxdepth 2 -type f -path "*/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/*" \
    -printf '%f\t%s\t%TY-%Tm-%Td %TH:%TM\t%p\n' | sort
}

# logs_line [ID...]: LINE, the calls for the streams of the jobs of the ids, else of list jobs, and logs.awk; empty where no id names a
# job. Accounting keeps the patterns of the logs from Slurm 23.11 on; before it the submit line and the script tell them, whose
# options sbatch --help lists
logs_line() {
  local fields=JobID,JobIDRaw,State,End,JobName,NodeList,WorkDir,Comment
  local -a vars=()
  LINE=
  acct_jobs "list logs" "$@" || return 0
  case " $(sacct --helpformat 2>/dev/null </dev/null | tr -s ' \t\n' '   ') " in *" StdOut "*) fields+=,StdOut,StdErr LINE='{ ' ;; *) LINE='{ sbatch --help; ' ;; esac
  if [ $# -gt 0 ]; then vars=("ids=$*"); elif [ -z "${OPT[all]-}" ]; then vars=("root=$(project_root)"); fi
  LINE+="echo squeue; $(quoted squeue -a -u "$USER" -h -r -O "JobArrayID:$SEP,JobID:$SEP,NodeList:$SEP,STDOUT:$SEP,STDERR:$SEP") || echo squeue failed; "
  LINE+="echo sacct; $(quoted sacct -n -P "--delimiter=$SEP" -X "${ACCT[@]}" -o "$fields,SubmitLine") || echo sacct failed; } | $(program logs ${vars[@]+"${vars[@]}"})"
}

cmd_list_logs() {
  parse_args "list logs" "$@"
  local LINE a
  task_ids
  logs_line ${ARGS[@]+"${ARGS[@]}"}
  if [ -z "$LINE" ]; then for a in "${ARGS[@]}"; do say "list logs: no logs of $a"; done; return 1; fi
  heading "list the logs of $(whose)"
  listed logs "$LINE | bash $(lib files.sh)$([ ${#ARGS[@]} -eq 0 ] || echo " $(quoted "${ARGS[@]}")") | sort -s -k1,1V"
}

cmd_cat() {
  parse_args cat "$@"
  local LINE id f rc=0 n recs= days
  local -a files=()
  mapfile -t ARGS < <(input_ids)
  [ "${#ARGS[@]}" -gt 0 ] || return 0
  task_ids
  logs_line "${ARGS[@]}"
  [ -z "$LINE" ] || { heading "find the logs of $(whose)"; recs=$(asked "$LINE | bash $(lib files.sh)" </dev/null) || true; }
  for id in "${ARGS[@]}"; do
    n=${#files[@]}
    mapfile -t -O "$n" files < <(log_filter "$id" <<<"$recs" | awk -F'\t' '$4 != "" && !seen[$4]++ { print $4 }')
    # else a file of the day folders named for the id, such as its GPU samples
    [ "${#files[@]}" -gt "$n" ] || days=${days-$(day_logs)}
    [ "${#files[@]}" -gt "$n" ] || mapfile -t -O "$n" files < <(log_filter "$id" <<<"$days" | cut -f4)
    [ "${#files[@]}" -gt "$n" ] || { say "cat: no logs of $id$({ cached jobs; cached logs; } | sort -u | nearest "$id")"; rc=1; }
  done
  [ "${#files[@]}" -gt 0 ] || return $rc
  heading "print the logs"
  if [ -n "${OPT[follow]-}" ]; then asked "$(quoted tail -n +1 -F -- "${files[@]}")"; return; fi
  for f in "${files[@]}"; do
    # a line names its file, and else its name stands before it
    [ "${#files[@]}" -eq 1 ] || [ -n "$ECHO" ] || printf '==> %s <==\n' "$f" >&2
    asked "$(quoted cat -- "$f")" || rc=1
  done
  return $rc
}
