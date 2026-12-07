# jobs.sh: submitting, recording, listing and acting on jobs.

# legacy_dirs: the folders of logs.legacy, one per line, ~ expanded
legacy_dirs() {
  local dir
  for dir in $(conf logs.legacy); do
    case $dir in "~" | "~/"*) dir=$HOME${dir#"~"} ;; esac
    [ ! -d "$dir" ] || printf '%s\n' "$dir"
  done
}

# history_records FILE: the jobs of an older history file, one JSON object per line, as records of the record file;
# none of a file that another run removes meanwhile
history_records() {
  local key here project text
  text=$(cat -- "$1" 2>/dev/null) || return 0
  key=$(basename "$1" .slurm.log) here=$(project_root)
  # the file is named for its project's path with / as -; a job's script under that path gives the path back
  project=$(KEY=$key HERE=$here awk '
    function key(d) { gsub(/\//, "-", d); return d }
    BEGIN { k = ENVIRON["KEY"]; here = ENVIRON["HERE"]; if (key(here) == k) { print here; exit } }
    { i = index($0, "\"script\":\"/"); if (!i) next
      d = substr($0, i + 10); sub(/".*/, "", d)
      while (sub(/\/[^\/]*$/, "", d) && d != "") if (key(d) == k) { print d; exit } }' <<<"$text")
  CLUSTER_NAME=$(cluster_name) PROJECT=$project LC_ALL=C awk "$AWK_ESC"'
    BEGIN { cluster = ENVIRON["CLUSTER_NAME"]; project = ENVIRON["PROJECT"] }
    # get KEY: the JSON string of KEY, its escapes undone, a \uXXXX as its UTF-8 bytes
    function get(key,   i, rest, out, c, e, cp, lo) {
      i = index($0, "\"" key "\":\""); if (!i) return ""
      rest = substr($0, i + length(key) + 4); out = ""
      while (rest != "") {
        c = substr(rest, 1, 1)
        if (c == "\"") break
        if (c != "\\") { out = out c; rest = substr(rest, 2); continue }
        e = substr(rest, 2, 1); rest = substr(rest, 3)
        if (e != "u") { out = out (e == "n" ? "\n" : e == "t" ? "\t" : e == "r" ? "\r" : e == "b" ? "\b" : e == "f" ? "\f" : e); continue }
        if ((cp = hex(substr(rest, 1, 4))) < 0) { out = out e; continue }
        rest = substr(rest, 5)
        if (cp >= 55296 && cp < 56320 && substr(rest, 1, 2) == "\\u" && (lo = hex(substr(rest, 3, 4))) >= 56320 && lo < 57344) {
          cp = 65536 + (cp - 55296) * 1024 + lo - 56320; rest = substr(rest, 7)
        }
        out = out utf8(cp)
      }
      return out
    }
    function hex(h,   i, v, d) {
      v = 0; h = tolower(h)
      for (i = 1; i <= 4; i++) { d = index("0123456789abcdef", substr(h, i, 1)) - 1; if (d < 0) return -1; v = v * 16 + d }
      return v
    }
    function utf8(cp) {
      if (cp < 128) return sprintf("%c", cp)
      if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
      if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
      return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
    }
    function q(s) { if (s ~ /^[A-Za-z0-9_.\/=:,@%+-]+$/) return s; gsub(/\047/, "\047\\\047\047", s); return "\047" s "\047" }
    {
      id = get("job_id"); if (id !~ /^[0-9]+$/) next
      script = get("script"); created = get("created")
      argv = (script == "wrap" || script == "" ? "" : q(script))
      n = split(get("args"), a, " "); for (i = 1; i <= n; i++) argv = argv (argv == "" ? "" : " ") q(a[i])
      wd = project; if (wd == "" && script ~ /^\//) { wd = script; sub(/\/[^\/]*$/, "", wd) }
      print id "\t" cluster "\t" substr(created, 1, 10) " " substr(created, 12, 5) "\t" esc(project) "\t" esc(wd) "\t" \
        get("commit") "\t" esc(get("branch")) "\t" esc(get("repo")) "\t" esc(get("out_path")) "\t" esc(get("err_path")) "\t" esc(argv)
    }' <<<"$text"
}

cmd_list_history() {
  parse_args "list history" "$@"
  local dir f
  legacy_dirs | while IFS= read -r dir; do
    for f in "$dir"/*.slurm.log; do [ ! -f "$f" ] || history_records "$f"; done
  done | sort -s -t $'\t' -k1,1n | output ID CLUSTER SUBMITTED PROJECT WORKDIR COMMIT BRANCH REMOTE OUT ERR ARGV
}

cmd_add_jobs() {
  parse_args "add jobs" "$@"
  local recs rc=0
  [ ! -t 0 ] || return 0
  recs=$(awk -F'\t' '
    NF != 11 || $1 !~ /^[0-9]+$/ { print "add jobs: line " NR " is not a job record" > "/dev/stderr"; bad = 1; next }
    { print }
    END { exit bad }') || rc=1
  [ -n "$recs" ] || return $rc
  if [ "$DRY" = 1 ]; then jobs_new <<<"$recs"; else jobs_add <<<"$recs"; fi
  return $rc
}


# batch_options [cached]: BATCH_TAKES and BATCH_LONG for each option `sbatch --help` lists, read once per run into
# BATCH_TABLE, which submit keeps in the cache folder as options.tsv for completion; TAKES is 1 for a required value,
# o for an optional one given only with =, 0 for none; LONG is the long spelling of a short one
batch_options() {
  [ ${#BATCH_TAKES[@]} -eq 0 ] || return 0
  local sp t l table
  if [ "${1-}" = cached ]; then
    table=$(cat "$CACHE_DIR/options.tsv" 2>/dev/null) || return 0
  else
    table=$(sbatch --help 2>/dev/null | awk '
      { s = $0; if (s !~ /^ +-/ || index(s, "-") > 9) next; sub(/^ +/, "", s); short = ""
        if (s ~ /^-[A-Za-z0-9],? +--/) { short = substr(s, 1, 2); s = substr(s, 3); sub(/^,? +/, "", s) }
        if (s !~ /^--[A-Za-z0-9]/) next
        long = s; sub(/[^-A-Za-z0-9].*/, "", long); rest = substr(s, length(long) + 1)
        takes = (rest ~ /^=/ ? 1 : rest ~ /^\[=/ ? "o" : 0)
        if (!seen[long]++) print long "\t" takes "\t" long
        if (short != "" && !seen[short]++) print short "\t" (takes == 1 ? 1 : 0) "\t" long }')
    [ -n "$table" ] || die "submit: the batch command's --help lists no options"
    BATCH_TABLE=$table
  fi
  while IFS=$'\t' read -r sp t l; do [ -z "$sp" ] || BATCH_TAKES[$sp]=$t BATCH_LONG[$sp]=$l; done <<<"$table"
}
declare -A BATCH_TAKES=() BATCH_LONG=()
BATCH_TABLE=
SB_EXTRA=()

# submit_parse WORD...: the words of submit as SB_OPTS (each option of the batch command as --long or --long=VALUE),
# SB_FORM (script, cmd or wrap), SB_SCRIPT, SB_ARGS, SB_CMD, SB_DRY and SB_WORDS (the words but --dry-run); the
# --wrap CMD and --after ID of older callers become --wrap=CMD and --dependency=afterok:ID
submit_parse() {
  local a name val i c k
  local -a m
  batch_options
  SB_OPTS=() SB_FORM= SB_SCRIPT= SB_ARGS=() SB_CMD=() SB_DRY=0 SB_WORDS=()
  while [ $# -gt 0 ]; do
    a=$1
    [ "$a" = --dry-run ] || SB_WORDS+=("$a")
    case $a in
      --)
        shift
        SB_WORDS+=("$@")
        if [ -z "$SB_FORM" ]; then SB_CMD=("$@") SB_FORM=cmd; else SB_ARGS+=("$@"); fi
        break ;;
      --dry-run) SB_DRY=1 ;;
      --after | --wrap)
        [ $# -ge 2 ] || usage_error "submit: $a needs a value"
        SB_WORDS+=("$2")
        if [ "$a" = --after ]; then SB_OPTS+=("--dependency=afterok:$2"); else SB_OPTS+=("--wrap=$2") SB_FORM=wrap; fi
        shift ;;
      --after=*) SB_OPTS+=("--dependency=afterok:${a#*=}") ;;
      --wrap=*) SB_OPTS+=("$a") SB_FORM=wrap ;;
      --?*)
        name=${a%%=*}
        if [ -z "${BATCH_TAKES[$name]+set}" ]; then
          m=()
          for k in "${!BATCH_TAKES[@]}"; do [[ $k != --* || $k != "$name"* ]] || m+=("$k"); done
          [ ${#m[@]} -ne 1 ] || name=${m[0]}
          [ -n "${BATCH_TAKES[$name]+set}" ] ||
            usage_error "submit: unknown option $name$(printf '%s\n' "${!BATCH_TAKES[@]}" | grep '^--' | nearest "$name")"
        fi
        if [[ $a == *=* ]]; then SB_OPTS+=("$name=${a#*=}")
        elif [ "${BATCH_TAKES[$name]-0}" = 1 ]; then
          [ $# -ge 2 ] || usage_error "submit: $a needs a value"
          SB_OPTS+=("$name=$2") SB_WORDS+=("$2")
          shift
        else SB_OPTS+=("$name"); fi ;;
      -?*)
        for ((i = 1; i < ${#a}; i++)); do
          c=-${a:i:1}
          [ -n "${BATCH_TAKES[$c]+set}" ] ||
            usage_error "submit: unknown option $c$(printf '%s\n' "${!BATCH_TAKES[@]}" | grep -v '^--' | nearest "$c")"
          if [ "${BATCH_TAKES[$c]-0}" = 1 ]; then
            if [ $((i + 1)) -lt ${#a} ]; then val=${a:i+1}
            else [ $# -ge 2 ] || usage_error "submit: $c needs a value"; val=$2 SB_WORDS+=("$2"); shift; fi
            SB_OPTS+=("${BATCH_LONG[$c]}=$val")
            break
          fi
          SB_OPTS+=("${BATCH_LONG[$c]:-$c}")
        done ;;
      *)
        case $SB_FORM in
          "") SB_SCRIPT=$a SB_FORM=script ;;
          wrap) usage_error "submit: --wrap takes no script" ;;
          *) SB_ARGS+=("$a") ;;
        esac ;;
    esac
    shift
  done
}

# opt_value NAME OPTION...: VALUE of the last NAME or NAME=VALUE among the options; status 1 when none names it
opt_value() {
  local name=$1 o found=1
  shift
  for o; do
    case $o in "$name") VALUE= found=0 ;; "$name"=*) VALUE=${o#*=} found=0 ;; esac
  done
  return $found
}

# script_directives SCRIPT: the words of the #SBATCH lines of a batch script, which end at its first command
script_directives() {
  awk 'NR == 1 && /^#!/ { next }
       /^#SBATCH[ \t]/ { s = $0; sub(/^#SBATCH[ \t]+/, "", s); sub(/[ \t]+#.*/, "", s); print s; next }
       /^[ \t]*(#|$)/ { next }
       { exit }' "$1"
}

# gpu_wrap DIR SECONDS CMD...: the job text that runs CMD and appends a GPU sample every SECONDS to DIR/<job>.gpu.tsv,
# or for a task of an array to DIR/<job>_<task>.gpu.tsv, so that no two nodes append to one file
gpu_wrap() {
  local dir=$1 s=$2 q
  shift 2
  q=$(shq "$@")
  printf '%s' '( while :; do nvidia-smi --query-gpu=index,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits | sed "s/, /\t/g; s/^/$(date +%s)\t${SLURM_ARRAY_TASK_ID:--}\t$(hostname -s)\t/" >>"'"$dir"'/${SLURM_ARRAY_JOB_ID:-$SLURM_JOB_ID}${SLURM_ARRAY_TASK_ID:+_$SLURM_ARRAY_TASK_ID}.gpu.tsv"; sleep '"$s"'; done ) & '"$q"'; r=$?; kill $! 2>/dev/null; exit $r'
}

# submit_lines: the commands on stdin, one per line, in the -- form: one line runs as `sh -c LINE`, several as one
# array whose task i runs line i + 1; the job is named after the first command
submit_lines() {
  local -a lines=() words=()
  local l i n text name=
  [ ! -t 0 ] || return 0
  while IFS= read -r l || [ -n "$l" ]; do [ -z "$l" ] || lines+=("$l"); done
  n=${#lines[@]}
  [ "$n" -gt 0 ] || return 0
  ! opt_value --array ${SB_OPTS[@]+"${SB_OPTS[@]}"} ||
    usage_error "submit: the lines on stdin make the array; throttle it with update ID ArrayTaskThrottle=N"
  read -ra words <<<"${lines[0]}"
  for l in ${words[@]+"${words[@]}"}; do [[ $l =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || { name=${l##*/}; break; }; done
  if [ -n "$name" ] && ! opt_value --job-name ${SB_OPTS[@]+"${SB_OPTS[@]}"}; then
    SB_OPTS+=("--job-name=$name") SB_WORDS+=("--job-name=$name")
  fi
  text=${lines[0]}
  if [ "$n" -gt 1 ]; then
    text='case $SLURM_ARRAY_TASK_ID in'
    for i in "${!lines[@]}"; do text+=$'\n'"$i) exec sh -c $(shq "${lines[i]}") ;;"; done
    text+=$'\n*) exit 2 ;;\nesac'
    SB_OPTS+=("--array=0-$((n - 1))") SB_WORDS+=("--array=0-$((n - 1))")
  fi
  SB_CMD=(sh -c "$text") SB_FORM=cmd
  SB_WORDS+=(-- "${SB_CMD[@]}")
}

cmd_submit() {
  local -a all=() logs=() canon=() cmd=() dirs=()
  local L day days= out err wd root id line rc=0 gpu a o tmp
  case ${1-} in -h | --help) help; return 0 ;; esac
  root=$(project_root)
  submit_parse "$@"
  [ "$SB_DRY" = 0 ] || DRY=1
  # options.tsv is replaced whole, so that a reader sees one table
  if [ "$DRY" = 0 ] && [ "$(cat "$CACHE_DIR/options.tsv" 2>/dev/null)" != "$BATCH_TABLE" ] &&
    mkdir -p "$CACHE_DIR" 2>/dev/null && tmp=$(mktemp "$CACHE_DIR/.options.XXXXXX" 2>/dev/null); then
    { printf '%s\n' "$BATCH_TABLE" >"$tmp" && mv -f "$tmp" "$CACHE_DIR/options.tsv"; } 2>/dev/null || rm -f "$tmp"
  fi
  if [ -z "$SB_FORM" ]; then submit_lines; [ -n "$SB_FORM" ] || return 0; fi
  SB_OPTS+=(${SB_EXTRA[@]+"${SB_EXTRA[@]}"})
  canon=(${SB_OPTS[@]+"${SB_OPTS[@]}"})
  case $SB_FORM in
    script)
      [ -f "$SB_SCRIPT" ] || [ ! -f "$root/$SB_SCRIPT" ] || SB_SCRIPT=$root/$SB_SCRIPT
      [ -f "$SB_SCRIPT" ] || die "submit: no such script: $SB_SCRIPT"
      canon+=("$SB_SCRIPT")
      [ ${#SB_ARGS[@]} -eq 0 ] || canon+=(-- "${SB_ARGS[@]}")
      # the script's own options, which those of the command line override
      local -a opts=("${SB_OPTS[@]}") args=(${SB_ARGS[@]+"${SB_ARGS[@]}"}) words=("${SB_WORDS[@]}")
      local script=$SB_SCRIPT
      read -ra dirs <<<"$(script_directives "$SB_SCRIPT" | tr '\n' ' ')"
      submit_parse ${dirs[@]+"${dirs[@]}"}
      dirs=(${SB_OPTS[@]+"${SB_OPTS[@]}"})
      SB_OPTS=("${opts[@]}") SB_ARGS=(${args[@]+"${args[@]}"}) SB_WORDS=("${words[@]}") SB_SCRIPT=$script SB_FORM=script ;;
    cmd)
      [ ${#SB_CMD[@]} -gt 0 ] || usage_error "submit: -- needs a command"
      canon+=(-- "${SB_CMD[@]}")
      opt_value --job-name ${SB_OPTS[@]+"${SB_OPTS[@]}"} || SB_OPTS+=("--job-name=${SB_CMD[0]##*/}") ;;
  esac
  [ ${#SB_EXTRA[@]} -gt 0 ] || canon=("${SB_WORDS[@]}")
  all=(${dirs[@]+"${dirs[@]}"} ${SB_OPTS[@]+"${SB_OPTS[@]}"})
  for a in "${all[@]}"; do
    o=${a%%=*} o=${o#--}
    [[ $a != --*=* ]] || [ -z "${CONF[submit.values.$o]-}" ] || check_values submit "${CONF[submit.values.$o]}" "${a#*=}"
  done
  wd=$(pwd -P)
  if opt_value --chdir "${all[@]}"; then case $VALUE in /*) wd=$VALUE ;; *) wd=$wd/$VALUE ;; esac; fi
  L=$(logs_dir) day=$L/$(date +%Y-%m-%d)
  # the job's logs go to the day folder unless the options or the script name a file for either stream
  if opt_value --output "${all[@]}" || opt_value --error "${all[@]}"; then
    if opt_value --output "${all[@]}"; then out=$VALUE
    elif opt_value --array "${all[@]}"; then out=slurm-%A_%a.out
    else out=slurm-%j.out; fi
    if opt_value --error "${all[@]}"; then err=$VALUE; else err=$out; fi
    case $out in /*) ;; *) out=$wd/$out ;; esac
    case $err in /*) ;; *) err=$wd/$err ;; esac
  else
    if opt_value --array "${all[@]}"; then out=$day/%A_%a.out err=$day/%A_%a.err; else out=$day/%j.out err=$day/%j.err; fi
    logs=("--output=$out" "--error=$err")
  fi
  if [ "$SB_FORM" = cmd ]; then
    gpu=$(conf logs.gpu_seconds)
    if [ -n "$gpu" ] && [[ $day != *[\"\$\`\\]* ]]; then SB_OPTS+=("--wrap=$(gpu_wrap "$day" "$gpu" "${SB_CMD[@]}")")
    else SB_OPTS+=("--wrap=exec $(shq "${SB_CMD[@]}")"); fi
  fi
  cmd=(sbatch --parsable ${logs[@]+"${logs[@]}"} ${SB_OPTS[@]+"${SB_OPTS[@]}"})
  [ "$SB_FORM" != script ] || cmd+=("$SB_SCRIPT" ${SB_ARGS[@]+"${SB_ARGS[@]}"})
  if [ "$DRY" = 1 ]; then shq "${cmd[@]}"; return 0; fi
  # the packer removes no day folder while a submit holds this lock, from making its folder until its job is recorded
  if [ ${#logs[@]} -gt 0 ] || [ -n "${gpu-}" ]; then
    mkdir -p "$L"
    hold "$L/.days.lock" "$L" -s
    days=$HELD
    mkdir -p "$day"
  fi
  line=$("${cmd[@]}") || rc=$?
  id=${line%%$'\n'*} id=${id%%;*}
  if [[ $id =~ ^[0-9]+$ ]]; then
    record "$id" "$(cluster_name)" "$(date '+%Y-%m-%d %H:%M')" "$root" "$wd" \
      "$(git -C "$root" rev-parse HEAD 2>/dev/null)" "$(git -C "$root" branch --show-current 2>/dev/null)" \
      "$(git -C "$root" remote get-url origin 2>/dev/null)" "$out" "$err" "$(shq "${canon[@]}")" | jobs_add >/dev/null
    printf '%s\n' "$id"
  fi
  [ -z "$days" ] || exec {days}>&-
  return $rc
}

cmd_cancel() {
  parse_args cancel "$@"
  local -a ids ok=()
  local id st rc=0 queue
  mapfile -t ids < <(input_ids)
  [ ${#ids[@]} -gt 0 ] || return 0
  for id in "${ids[@]}"; do valid_id "$id" || usage_error "cancel: not a job id: $id"; done
  # an id the user's queue lacks is an error, and the others are cancelled
  if queue=$(squeue -u "$USER" -h -r -o '%i %F' </dev/null 2>/dev/null); then
    while IFS=$'\t' read -r st id; do
      if [ "$st" = ok ]; then ok+=("$id"); else say "cancel: no queued job $id$(tr ' ' '\n' <<<"$queue" | sort -u | nearest "$id")"; rc=1; fi
    done < <(printf '%s\n' "${ids[@]}" | awk -v q="$queue" '
      BEGIN { n = split(q, l, "\n"); for (i = 1; i <= n; i++) { split(l[i], f, " "); have[f[1]] = 1; have[f[2]] = 1 } }
      { j = $0; sub(/_.*/, "", j); print (($0 in have) || ($0 ~ /_\[/ && (j in have)) ? "ok" : "no") "\t" $0 }')
  else ok=("${ids[@]}"); fi
  [ ${#ok[@]} -gt 0 ] || return $rc
  if [ "$DRY" = 0 ]; then printf '%s\n' "${ok[@]}" | xargs -r -n 500 scancel || rc=1; fi
  printf '%s\n' "${ok[@]}"
  return $rc
}

# task_list STATES: of the JobID|State lines of a job on stdin, the tasks in STATES as an --array list, or - for a
# single job in STATES; nothing when none is
task_list() {
  awk -F'|' -v re="$1" '
    NR == 1 { array = ($1 ~ /_/) }
    { s = $2; sub(/ .*/, "", s) } s !~ re { next }
    !array { print "-"; exit }
    { t = $1; sub(/^[0-9]+_/, "", t); gsub(/[][]/, "", t); sub(/%.*/, "", t); n = split(t, l, ",")
      for (i = 1; i <= n; i++) if (split(l[i], b, "-") == 2) { for (x = b[1]; x <= b[2]; x++) print x } else print l[i] }' |
    sort -u -k1,1n | awk '
      $1 == "-" { print; exit }
      NR == 1 { a = b = $1; next } $1 == b + 1 { b = $1; next }
      { out = out sep (a == b ? a : a "-" b); sep = ","; a = b = $1 }
      END { if (NR && a != "") print out sep (a == b ? a : a "-" b) }'
}

cmd_resubmit() {
  parse_args resubmit "$@"
  local id job rec wd commit argv list head rows rc=0
  local -a ids
  # every id is read before a submit takes the lock of the record file, so that a list that holds it while it writes
  # into this one ends
  mapfile -t ids < <(input_ids)
  for id in ${ids[@]+"${ids[@]}"}; do
    valid_id "$id" || { say "resubmit: not a job id: $id"; rc=1; continue; }
    job=${id%%_*}
    rec=$(jobs_records | awk -F'\t' -v j="$job" '$1 "" == j "" { r = $0 } END { if (r != "") print r }')
    [ -n "$rec" ] || { say "resubmit: no job $id in the record file$(jobs_records | cut -f1 | nearest "$id")"; rc=1; continue; }
    split_record "$rec"
    wd=$(tsv_unesc "${FIELDS[4]}") commit=${FIELDS[5]} argv=$(tsv_unesc "${FIELDS[10]-}")
    if [[ $id == *_* ]]; then list=${id#*_}
    else
      rows=$(sacct -X -n -P -j "$job" -o JobID,State </dev/null) || { say "$id: sacct failed"; rc=1; continue; }
      list=$(task_list "$(state_regex "$(conf jobs.resubmit)")" <<<"$rows")
    fi
    [ -n "$list" ] || { say "$id: no tasks in $(conf jobs.resubmit)"; continue; }
    unshq "$argv" || { say "$id: cannot read its submit words"; rc=1; continue; }
    head=$(git -C "$wd" rev-parse HEAD 2>/dev/null || true)
    [ -z "$commit" ] || [ -z "$head" ] || [ "$commit" = "$head" ] || say "$id: submitted at ${commit:0:10}; HEAD is now ${head:0:10}"
    (
      cd "$wd" || exit 1
      SB_EXTRA=()
      [ "$list" = - ] || SB_EXTRA=("--array=$list")
      cmd_submit ${SHQ_WORDS[@]+"${SHQ_WORDS[@]}"}
    ) </dev/null || rc=1
  done
  return $rc
}

# jobs_table jobs|tasks: the records of list jobs or list tasks for OPT and ARGS, from the record file, squeue and sacct
jobs_table() {
  local mode=$1 root since= ids= a
  local -a acct=(sacct -X -n -P "--delimiter=$TAB" -o JobID,State,Partition,JobName,Submit,Start,Elapsed,NodeList,Reason,ExitCode,WorkDir,SubmitLine,End)
  root=$(project_root)
  if [ ${#ARGS[@]} -gt 0 ]; then
    for a in "${ARGS[@]}"; do valid_id "$a" || usage_error "list $mode: not a job id: $a"; done
    ids="${ARGS[*]}"
    acct+=(-j "$(printf '%s\n' "${ARGS[@]}" | sed 's/_.*//' | sort -un | paste -sd,)")
  else
    since=$(date -d "${OPT[since]:-$(conf jobs.since)}" '+%Y-%m-%dT%H:%M:%S' 2>/dev/null) ||
      usage_error "list $mode: not a date: ${OPT[since]:-$(conf jobs.since)}"
    acct+=(-u "$USER" -S "$since")
  fi
  [ -z "${OPT[state]-}" ] || check_states "list $mode" "${OPT[state]}"
  {
    jobs_records | sed 's/^/R\t/'
    squeue -u "$USER" -h -r -o "%F_%K$TAB%T$TAB%P$TAB%j$TAB%V$TAB%S$TAB%M$TAB%N$TAB%r$TAB-$TAB%Z$TAB%o$TAB-" | sed 's/^/Q\t/' ||
      say "squeue failed; queued jobs are missing"
    "${acct[@]}" | sed 's/^/A\t/' || say "sacct failed; ended jobs are missing"
  } | ROOT=$root REC_ROOT=$(tsv_esc "$root") LC_ALL=C awk -F'\t' -v OFS='\t' -v mode="$mode" -v all="${OPT[all]-}" \
      -v ids="$ids" -v failed="$(state_regex failed)" -v active="$(state_regex active)" \
      -v since="$(tr T ' ' <<<"${since:0:16}")" "$AWK_ESC"'
    function t(s) { if (s ~ /^(|N\/A|Unknown|None|\(null\))$/) return "-"; sub(/T/, " ", s); return substr(s, 1, 16) }
    function secs(e,   d, n, p) {
      d = 0; if (e ~ /-/) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
      n = split(e, p, ":"); return d * 86400 + (n == 3 ? p[1] * 3600 + p[2] * 60 + p[3] : n == 2 ? p[1] * 60 + p[2] : p[1] + 0)
    }
    function dash(s) { return s ~ /^(|None|None assigned|\(null\))$/ ? "-" : s }
    function row(job, tk,   k) {
      k = job SUBSEP tk
      if (k in seen) return
      seen[k] = 1; K[++nk] = k; J[nk] = job; T[nk] = tk; S[nk] = st; P[nk] = $4; N[nk] = $5; SU[nk] = t($6)
      ST[nk] = t($7); E[nk] = $8; ND[nk] = dash($9); R[nk] = dash($10); X[nk] = dash($11); EN[nk] = t($14)
      if (!(job in first)) { first[job] = nk; order[++nj] = job }
    }
    # the path of this project, and that path as the record file holds it, escaped
    BEGIN { root = ENVIRON["ROOT"]; rec_root = ENVIRON["REC_ROOT"]
            n = split(ids, a, " "); for (i = 1; i <= n; i++) { split(a[i], p, "_"); want[p[1]] = 1; if (2 in p) wtask[p[1] SUBSEP p[2]] = 1; else wjob[p[1]] = 1 } }
    $1 == "R" { proj[$2] = $5; sub_[$2] = $4; commit[$2] = substr($7, 1, 10); argv[$2] = $12; rec[++nr] = $2; next }
    {
      split($2, id, "_"); job = id[1]; tk = id[2]; if (tk == "" || tk == "N/A") tk = "-"
      if (n) { if (!(job in want)) next }
      else if (!all && proj[job] "" != rec_root "" && $12 "" != root "" && index($12, root "/") != 1) next
      st = $3; sub(/ .*/, "", st)
      if ($1 == "A" && $13 != "") cmd[job] = $13; else if (!(job in cmd)) cmd[job] = $13
      if (tk !~ /^\[/) { row(job, tk); next }
      r = substr(tk, 2, length(tk) - 2); sub(/%.*/, "", r); m = split(r, parts, ",")
      for (i = 1; i <= m; i++) if (split(parts[i], b, "-") == 2) { for (x = b[1]; x <= b[2]; x++) row(job, x) } else row(job, parts[i])
    }
    END {
      for (i = 1; i <= nk; i++) {
        if (mode == "tasks") {
          if (n && !(J[i] in wjob) && !((J[i] SUBSEP T[i]) in wtask)) continue
          print (T[i] == "-" ? J[i] : J[i] "_" T[i]), S[i], ST[i], E[i], ND[i], R[i], X[i], EN[i]
          continue
        }
        j = J[i]; c[j]++; if (T[i] != "-") arr[j] = 1
        if (S[i] == "COMPLETED") done_[j]++
        else if (S[i] == "RUNNING") { run[j]++; if (ND[i] != "-" && !((j SUBSEP ND[i]) in hn)) { hn[j SUBSEP ND[i]] = 1; nodes[j] = nodes[j] (nodes[j] == "" ? "" : ",") ND[i] } }
        else if (S[i] ~ active) { pend[j]++; if (!(j in pst)) { pst[j] = S[i]; why[j] = R[i] } }
        else if (S[i] ~ failed) { fail[j]++; if (!(j in fst)) fst[j] = S[i] }
        else if (!(j in ost)) ost[j] = S[i]
        if (ST[i] != "-" && (!(j in start) || ST[i] < start[j])) start[j] = ST[i]
        if (SU[i] != "-" && (!(j in subm) || SU[i] < subm[j])) subm[j] = SU[i]
        if (!(j in el) || secs(E[i]) > secs(el[j])) el[j] = E[i]
      }
      if (mode == "tasks") exit
      for (o = 1; o <= nj; o++) {
        j = order[o]; f = first[j]
        s = run[j] ? "RUNNING" : pend[j] ? pst[j] : fail[j] ? fst[j] : (j in ost) ? ost[j] : "COMPLETED"
        print j, s, (arr[j] ? done_[j] + 0 "/" run[j] + 0 "/" pend[j] + 0 "/" fail[j] + 0 "/" c[j] : "-"), N[f], P[f],
          (j in sub_ ? sub_[j] : (j in subm ? subm[j] : "-")), (j in start ? start[j] : "-"), el[j],
          (j in nodes ? nodes[j] : "-"), (pend[j] && !run[j] ? why[j] : "-"), (commit[j] == "" ? "-" : commit[j]),
          (j in argv ? argv[j] : dash(esc(cmd[j])))
      }
      # recorded jobs that neither the queue nor accounting knows, such as those of another cluster
      for (o = 1; o <= nr; o++) {
        j = rec[o]
        if (j in first || j in shown) continue
        if (n ? !(j in want) : (!all && proj[j] "" != rec_root "") || sub_[j] < since) continue
        shown[j] = 1
        print j, "-", "-", "-", "-", sub_[j], "-", "-", "-", "-", (commit[j] == "" ? "-" : commit[j]), argv[j]
      }
    }' | sort -s -t "$TAB" -k1,1V
}

# state_rows ROWS: the rows whose second field starts with a state of --state, all without it
state_rows() {
  [ -n "$1" ] || return 0
  if [ -z "${OPT[state]-}" ]; then printf '%s\n' "$1"; return; fi
  STATES=$(state_words "${OPT[state]}") awk -F'\t' '
    BEGIN { n = split(ENVIRON["STATES"], s, ",") }
    { for (i = 1; i <= n; i++) if (index($2, s[i]) == 1) { print; next } }' <<<"$1"
}

cmd_list_jobs() {
  parse_args "list jobs" "$@"
  local rows
  rows=$(jobs_table jobs)
  state_rows "$rows" | output ID STATE TASKS NAME PARTITION SUBMITTED START ELAPSED NODES REASON COMMIT COMMAND
  missing_ids "list jobs" "$rows"
}

cmd_list_tasks() {
  parse_args "list tasks" "$@"
  local rows
  rows=$(jobs_table tasks)
  state_rows "$rows" | output ID STATE START ELAPSED NODES REASON EXIT END
  missing_ids "list tasks" "$rows"
}

# job_settings ID: KEY TAB VALUE for each setting `scontrol show job -o` shows for a job, its first record for an array
job_settings() {
  { scontrol show job -o "$1" </dev/null 2>/dev/null || true; } | head -1 | awk -v OFS='\t' '
    { n = split($0, t, " ")
      for (i = 1; i <= n; i++)
        if (match(t[i], /^[A-Za-z][A-Za-z0-9_\/:]*=/)) { k[++m] = substr(t[i], 1, RLENGTH - 1); v[m] = substr(t[i], RLENGTH + 1) }
        else if (m) v[m] = v[m] " " t[i]
      for (i = 1; i <= m; i++) { gsub(/\\/, "\\\\", v[i]); print k[i], v[i] } }'
}

# project_jobs: the ids of the user's queued jobs recorded from this project or with their working folder in it
project_jobs() {
  local root
  root=$(project_root)
  { jobs_records | sed 's/^/R\t/'; squeue -u "$USER" -h -o "%F$TAB%Z" | sed 's/^/Q\t/'; } |
    ROOT=$root REC_ROOT=$(tsv_esc "$root") awk -F'\t' '
      BEGIN { root = ENVIRON["ROOT"]; rec_root = ENVIRON["REC_ROOT"] }
      $1 == "R" { proj[$2] = $5; next }
      (proj[$2] "" == rec_root "" || $3 "" == root "" || index($3, root "/") == 1) && !seen[$2]++ { print $2 }' | sort -n
}

cmd_list_settings() {
  parse_args "list settings" "$@"
  local id out rows= rc=0 given=${#ARGS[@]}
  [ "$given" -gt 0 ] || mapfile -t ARGS < <(project_jobs)
  for id in ${ARGS[@]+"${ARGS[@]}"}; do
    valid_id "$id" || usage_error "list settings: not a job id: $id"
    out=$(job_settings "$id")
    if [ -n "$out" ]; then rows+=$(sed "s/^/$id\t/" <<<"$out")$'\n'
    elif [ "$given" -gt 0 ]; then say "list settings: no job $id$(cached jobs | nearest "$id")"; rc=1; fi
  done
  printf '%s' "$rows" | output ID KEY VALUE
  return $rc
}

# same_value KEY A B: whether two values of a job setting mean the same: times in minutes, memory in megabytes, and
# any other value as the same string
same_value() {
  KEY=$1 OLD=$2 NEW=$3 awk '
    function mins(s,   d, p, n) {
      if (s !~ /^[0-9]+(-[0-9]+)?(:[0-9]+){0,2}$/) return s
      d = 0; if (s ~ /-/) { d = substr(s, 1, index(s, "-") - 1); s = substr(s, index(s, "-") + 1); n = split(s, p, ":")
        return d * 1440 + p[1] * 60 + (n > 1 ? p[2] : 0) + (n > 2 ? p[3] / 60 : 0) }
      n = split(s, p, ":"); return n == 3 ? p[1] * 60 + p[2] + p[3] / 60 : n == 2 ? p[1] + p[2] / 60 : p[1] + 0
    }
    function mb(s,   u) { u = toupper(substr(s, length(s))); if (s !~ /^[0-9.]+[KMGT]?$/) return s
      return u == "K" ? s / 1024 : u == "G" ? s * 1024 : u == "T" ? s * 1048576 : s + 0 }
    BEGIN { k = ENVIRON["KEY"]; a = ENVIRON["OLD"] ""; b = ENVIRON["NEW"] ""
            if (k ~ /^Time(Limit|Min)$/) { a = mins(a); b = mins(b) } else if (k ~ /^MinMemory/) { a = mb(a); b = mb(b) }
            exit !(a == b) }'
}

# update_one ID KEY=VALUE...: change the settings of one job that differ from what it has, and print each changed one
update_one() {
  local id=$1 kv k v out bad=0
  local -a change=() applied=()
  local -A now=()
  shift
  while IFS=$'\t' read -r k v; do [[ $v != *\\* ]] || v=$(tsv_unesc "$v"); now[$k]=$v; done < <(job_settings "$id")
  [ ${#now[@]} -gt 0 ] || { say "update: no job $id$(cached jobs | nearest "$id")"; return 1; }
  for kv; do same_value "${kv%%=*}" "${now[${kv%%=*}]-}" "${kv#*=}" || change+=("$kv"); done
  [ ${#change[@]} -gt 0 ] || return 0
  if [ "$DRY" = 1 ]; then applied=("${change[@]}")
  elif out=$(scontrol update "JobId=$id" "${change[@]}" </dev/null 2>&1); then applied=("${change[@]}")
  else
    # scontrol can fail on one key, as on a time limit the QOS refuses for running tasks, and still apply the others
    now=()
    while IFS=$'\t' read -r k v; do [[ $v != *\\* ]] || v=$(tsv_unesc "$v"); now[$k]=$v; done < <(job_settings "$id")
    for kv in "${change[@]}"; do
      if same_value "${kv%%=*}" "${now[${kv%%=*}]-}" "${kv#*=}"; then applied+=("$kv"); else bad=1; fi
    done
    say "$id: scontrol: ${out:-failed}"
  fi
  for kv in ${applied[@]+"${applied[@]}"}; do record "$id" "${kv%%=*}" "${kv#*=}"; done
  return $bad
}

declare -A UKEYS=()
# check_pair KEY VALUE: PAIR, KEY=VALUE with the key as update.keys spells it, case aside, or empty for a key outside
# update.keys; exit 2 for a value outside the list update.values names for the key
check_pair() {
  local k
  if [ ${#UKEYS[@]} -eq 0 ]; then for k in $(conf_list update.keys); do UKEYS[${k,,}]=$k; done; fi
  PAIR= k=${UKEYS[${1,,}]-}
  [ -n "$k" ] || return 0
  [ -z "${CONF[update.values.$k]-}" ] || check_values update "${CONF[update.values.$k]}" "$2"
  PAIR=$k=$2
}

cmd_update() {
  parse_args update "$@"
  local a id k v rc=0 i refreshed=0
  local -a ids=() pairs=() recs=()
  local -A skeys=()
  if [ ${#ARGS[@]} -gt 0 ]; then
    for a in "${ARGS[@]}"; do
      if [[ $a == *=* ]]; then
        check_pair "${a%%=*}" "${a#*=}"
        [ -n "$PAIR" ] || usage_error "update: ${a%%=*} is not in update.keys$(conf_list update.keys | nearest "${a%%=*}")"
        pairs+=("$PAIR")
      else
        valid_id "$a" || usage_error "update: not a job id: $a"
        ids+=("$a")
      fi
    done
    [ ${#ids[@]} -gt 0 ] && [ ${#pairs[@]} -gt 0 ] || usage_error "update: give ID... KEY=VALUE..."
    for id in "${ids[@]}"; do update_one "$id" "${pairs[@]}" || rc=1; done
    return $rc
  fi
  [ ! -t 0 ] || return 0
  # ID KEY VALUE records, as list settings prints them; a key outside update.keys passes when list settings has it
  while IFS= read -r a; do [ -z "$a" ] || skeys[$a]=1; done < <(cached settings 2)
  while IFS=$'\t' read -r id k v; do
    [ -n "$id" ] || continue
    valid_id "$id" || usage_error "update: not a job id: $id"
    [[ $v != *\\* ]] || v=$(tsv_unesc "$v")
    check_pair "$k" "$v"
    if [ -z "$PAIR" ]; then
      if [ -z "${skeys[$k]+set}" ] && [ "$refreshed" = 0 ]; then
        "$SLURMCTL_SELF" list settings "$id" </dev/null >/dev/null 2>&1 || true
        refreshed=1 skeys=()
        while IFS= read -r a; do [ -z "$a" ] || skeys[$a]=1; done < <(cached settings 2)
      fi
      [ ${#skeys[@]} -eq 0 ] || [ -n "${skeys[$k]+set}" ] ||
        usage_error "update: $id: no key $k$({ conf_list update.keys; printf '%s\n' "${!skeys[@]}"; } | sort -u | nearest "$k")"
      continue
    fi
    recs+=("$id" "$PAIR")
  done
  for ((i = 0; i < ${#recs[@]}; i += 2)); do
    if [ ${#pairs[@]} -gt 0 ] && [ "${recs[i]}" != "$id" ]; then update_one "$id" "${pairs[@]}" || rc=1; pairs=(); fi
    id=${recs[i]} pairs+=("${recs[i + 1]}")
  done
  [ ${#pairs[@]} -eq 0 ] || update_one "$id" "${pairs[@]}" || rc=1
  return $rc
}
