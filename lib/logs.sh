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

# AWK_LOGS: awk functions: first_host(L) of a host list such as a[1-3,05],b; expand(P, JOB, TASK, RAW, NAME, NODE, DIR),
# the file of output pattern P in DIR, \001 for a field only Slurm fills in; opts(S, I), the OUT, ERR and SCRIPT sbatch
# reads from word I of S on by TAKES and LONG; directives(F), the words of the #SBATCH lines of the script F
AWK_LOGS='
function first_host(l,    pre, r, c) {
    if (l ~ /^(|None|None assigned|\(null\))$/) return ""
    c = index(l, ",")
    if (!match(l, /\[[^]]*\]/) || (c && c < RSTART)) { sub(/,.*/, "", l); return l }
    pre = substr(l, 1, RSTART - 1); r = substr(l, RSTART + 1, RLENGTH - 2); sub(/[-,].*/, "", r)
    return pre r
}
function expand(p, job, task, raw, name, node, dir,    o, w, c, v) {
    if (p ~ /^(|\(null\))$/) return ""
    if (p !~ /^\//) { if (dir ~ /^(|\(null\))$/) return ""; p = dir "/" p }
    o = ""
    while (p != "") {
        if (substr(p, 1, 2) == "%%") { o = o "%"; p = substr(p, 3); continue }
        if (!match(p, /^%[0-9]*[A-Za-z]/)) { o = o substr(p, 1, 1); p = substr(p, 2); continue }
        w = substr(p, 2, RLENGTH - 2) + 0; c = substr(p, RLENGTH, 1); p = substr(p, RLENGTH + 1)
        v = c == "j" ? raw : c == "A" ? job : c == "a" ? (task == "" ? "4294967294" : task) : c == "b" ? (task == "" ? "4" : task % 10) : \
            c == "x" ? name : c == "u" ? ENVIRON["USER"] : c == "N" ? node : ""
        if (v == "") v = "\001"
        else if (c ~ /[jAab]/) while (length(v) < w) v = "0" v
        o = o v
    }
    return o
}
function opts(s, i,    w, n, o, v, k, c) {
    n = split(s, w, /[ \t]+/)
    for (; i <= n; i++) {
        if ((o = w[i]) == "") continue
        if (o == "--" || o !~ /^-./) { SCRIPT = o == "--" ? w[i + 1] : o; return }
        v = ""
        if (o ~ /^--/) { if ((k = index(o, "="))) { v = substr(o, k + 1); o = substr(o, 1, k - 1) } else if (TAKES[o] == 1) v = w[++i] }
        else for (k = 2; k <= length(o); k++) if (TAKES[c = "-" substr(o, k, 1)] == 1) { v = k < length(o) ? substr(o, k + 1) : w[++i]; o = LONG[c]; break }
        if (o == "--wrap") return
        if (o == "--output") OUT = v; else if (o == "--error") ERR = v
    }
}
function directives(f,    s, n, out) {
    while ((getline s < f) > 0) {
        if (++n == 1 && s ~ /^#!/) continue
        if (s ~ /^#SBATCH[ \t]/) { sub(/^#SBATCH[ \t]+/, "", s); sub(/[ \t]+#.*/, "", s); out = out " " s; continue }
        if (s !~ /^[ \t]*(#|$)/) break
    }
    close(f)
    return out
}'

# log_streams [ID...]: ID TAB STATE TAB END TAB STREAM TAB FILE of the out and err of each started task of the jobs of
# the ids, else of list jobs, by the queue, accounting, the submit line, the script's #SBATCH lines or Slurm's default
log_streams() {
  local root std= k
  acct_jobs "list logs" "$@" || return 0
  root=$(project_root)
  # accounting keeps the patterns of the logs from Slurm 23.11 on; before it, the submit line and the script tell them
  case " $(sacct --helpformat 2>/dev/null </dev/null | tr -s ' \t\n' '   ') " in *" StdOut "*) std=1 ;; esac
  [ -n "$std" ] || batch_options
  {
    for k in "${!BATCH_TAKES[@]}"; do printf 'B\t%s\t%s\t%s\n' "$k" "${BATCH_TAKES[$k]}" "${BATCH_LONG[$k]}"; done
    wrap squeue -a -u "$USER" -h -r -O "JobArrayID:$SEP,JobID:$SEP,NodeList:$SEP,STDOUT:$SEP,STDERR:$SEP" </dev/null |
      fields Q 6 || say "squeue failed; the logs of queued jobs are read from accounting"
    accounting A "JobID,JobIDRaw,State,End,JobName,NodeList,WorkDir,Comment${std:+,StdOut,StdErr},SubmitLine" -X "${ACCT[@]}" ||
      say "sacct failed; logs are missing"
  } | ROOT=$root IDS="$*" ALL=${OPT[all]-} STD=$std LC_ALL=C awk -F'\t' -v OFS='\t' "$AWK_COMMENT$AWK_LOGS"'
    BEGIN { root = ENVIRON["ROOT"]; all = ENVIRON["ALL"]; std = ENVIRON["STD"]
            n = split(ENVIRON["IDS"], a, " ")
            for (i = 1; i <= n; i++) { t = a[i]; sub(/\..*/, "", t); if (index(t, "_")) wtask[t] = 1; else wjob[t] = 1 } }
    $1 == "B" { TAKES[$2] = $3; LONG[$2] = $4; next }
    $1 == "Q" { qraw[$2] = $3; qnode[$2] = $4; qout[$2] = $5; qerr[$2] = $6; next }
    $1 == "A" {
      id = $2; st = $4; sub(/ .*/, "", st)
      if (id ~ /\[/ || st == "PENDING") next
      job = id; task = ""; if ((k = index(id, "_")) > 0) { job = substr(id, 1, k - 1); task = substr(id, k + 1) }
      if (n && !(job in wjob) && !(id in wtask)) next
      f = std ? 12 : 10; line = $f; for (i = f + 1; i <= NF; i++) line = line "\t" $i
      if (!n && !all && !mine(job_comment($9, line), $8, root)) next
      if (line ~ /^([^ ]*\/)?(srun|salloc)( |$)/) next
      raw = $3; node = first_host($7)
      if (id in qout) { o = qout[id]; e = qerr[id]; raw = qraw[id]; if (qnode[id] != "") node = first_host(qnode[id]) }
      else if (std) { o = $10; e = $11 }
      else {
        if (!(job in lo)) {
          SCRIPT = ""; opts(line, 2); OUT = ERR = ""
          if (SCRIPT != "") opts(directives(SCRIPT ~ /^\// ? SCRIPT : $8 "/" SCRIPT), 1)
          opts(line, 2); lo[job] = OUT; le[job] = ERR
        }
        o = lo[job]; e = le[job]
      }
      if (o ~ /^(|\(null\))$/) o = (task == "" ? "slurm-%j.out" : "slurm-%A_%a.out")
      if (e ~ /^(|\(null\))$/) e = o
      o = expand(o, job, task, raw, $6, node, $8); e = expand(e, job, task, raw, $6, node, $8)
      if (o != "") print id, st, $5, "out", o
      if (e != "") print id, st, $5, "err", e
    }'
}

# glob_of FILE: FILE as a glob, its text matched as written and each byte \001 as *
glob_of() { S=$1 awk 'BEGIN { s = ENVIRON["S"]; gsub(/[][\\*?(]/, "\\\\&", s); gsub(/\001/, "*", s); printf "%s", s }'; }

# log_files STREAMS: ID.STREAM TAB SIZE TAB MODIFIED TAB PATH for each file of a line of log_streams, \001 matched as any text
log_files() {
  local map stats p
  [ -n "$1" ] || return 0
  map=$(cut -f5 <<<"$1" | sort -u | while IFS= read -r p; do
      if [[ $p != *$'\001'* ]]; then printf '%s\t%s\n' "$p" "$p"; continue; fi
      { compgen -G "$(glob_of "$p")" || true; } | P=$p awk -v OFS='\t' '{ print ENVIRON["P"], $0 }'
    done)
  stats=$([ -z "$map" ] || cut -f2 <<<"$map" | sort -u | tr '\n' '\0' |
    xargs -0 -r sh -c 'exec find "$@" -maxdepth 0 -type f -printf "%p\t%s\t%TY-%Tm-%Td %TH:%TM\n" 2>/dev/null' sh) || true
  { [ -z "$map" ] || sed 's/^/M\t/' <<<"$map"
    [ -z "$stats" ] || sed 's/^/S\t/' <<<"$stats"
    sed 's/^/R\t/' <<<"$1"; } | LC_ALL=C awk -F'\t' -v OFS='\t' '
    $1 == "M" { mp[$2, ++nm[$2]] = $3; next }
    $1 == "S" { size[$2] = $3; mod[$2] = $4; next }
    { for (k = 1; k <= nm[$6]; k++) if ((f = mp[$6, k]) in size) print $2 "." $5, size[f], mod[f], f }'
}

cmd_list_logs() {
  parse_args "list logs" "$@"
  local rows a rc=0
  task_ids
  acct_jobs "list logs" ${ARGS[@]+"${ARGS[@]}"} || true # log_streams runs in a subshell, where a bad date would not stop this command
  rows=$(log_files "$(log_streams ${ARGS[@]+"${ARGS[@]}"})" | log_filter ${ARGS[@]+"${ARGS[@]}"} |
    awk -F'\t' '!seen[$4]++' | sort -s -t "$TAB" -k1,1V)
  printf '%s' "${rows:+$rows$'\n'}" | output ID SIZE MODIFIED PATH
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    [ -n "$(log_filter "$a" <<<"$rows")" ] || { say "list logs: no logs of $a$({ cached jobs; cached logs; } | sort -u | nearest "$a")"; rc=1; }
  done
  return $rc
}

cmd_cat() {
  parse_args cat "$@"
  local id f rc=0 n recs days
  local -a files=()
  mapfile -t ARGS < <(input_ids)
  [ "${#ARGS[@]}" -gt 0 ] || return 0
  task_ids
  recs=$(log_files "$(log_streams "${ARGS[@]}")")
  for id in "${ARGS[@]}"; do
    n=${#files[@]}
    mapfile -t -O "$n" files < <(log_filter "$id" <<<"$recs" | awk -F'\t' '$4 != "" && !seen[$4]++ { print $4 }')
    # else a file of the day folders named for the id, such as its GPU samples
    [ "${#files[@]}" -gt "$n" ] || days=${days-$(day_logs)}
    [ "${#files[@]}" -gt "$n" ] || mapfile -t -O "$n" files < <(log_filter "$id" <<<"$days" | cut -f4)
    [ "${#files[@]}" -gt "$n" ] || { say "cat: no logs of $id$({ cached jobs; cached logs; } | sort -u | nearest "$id")"; rc=1; }
  done
  [ "${#files[@]}" -gt 0 ] || return $rc
  [ -z "${OPT[follow]-}" ] || exec tail -n +1 -F -- "${files[@]}"
  for f in "${files[@]}"; do
    [ "${#files[@]}" -eq 1 ] || printf '==> %s <==\n' "$f" >&2
    cat -- "$f" || rc=1
  done
  return $rc
}
