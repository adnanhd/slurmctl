# jobs.sh: submitting, listing and acting on jobs, each read from Slurm: squeue, sacct and scontrol.

# batch_options [cached]: BATCH_TAKES and BATCH_LONG for each option `sbatch --help` lists, read once per run into
# BATCH_TABLE, which submit keeps in the cache folder as options.tsv for completion; TAKES is 1 for a required value,
# o for an optional one given only with =, 0 for none; LONG is the long spelling of a short one
batch_options() {
  [ ${#BATCH_TAKES[@]} -eq 0 ] || return 0
  local sp t l table
  if [ "${1-}" = cached ]; then
    table=$(cat "$CACHE_DIR/options.tsv" 2>/dev/null) || return 0
  else
    table=$(sbatch --help 2>/dev/null | common '{ help_option($0) } END { for (o in LONG) print o "\t" TAKES[o] "\t" LONG[o] }' | sort)
    [ -n "$table" ] || die "submit: the batch command's --help lists no options"
    BATCH_TABLE=$table
  fi
  while IFS=$'\t' read -r sp t l; do [ -z "$sp" ] || BATCH_TAKES[$sp]=$t BATCH_LONG[$sp]=$l; done <<<"$table"
}
declare -A BATCH_TAKES=() BATCH_LONG=()
BATCH_TABLE=
SB_EXTRA=() AGAIN=  # the options and the words of the heading that resubmit adds

# submit_parse WORD...: the words of submit as SB_OPTS (each option of the batch command as --long or --long=VALUE),
# SB_FORM (script, cmd or wrap), SB_SCRIPT, SB_ARGS, SB_CMD and SB_DRY; the --wrap CMD and --after ID of older callers
# become --wrap=CMD and --dependency=afterok:ID
submit_parse() {
  local a name val i c k
  local -a m
  batch_options
  SB_OPTS=() SB_FORM= SB_SCRIPT= SB_ARGS=() SB_CMD=() SB_DRY=0
  while [ $# -gt 0 ]; do
    a=$1
    case $a in
      --)
        shift
        if [ -z "$SB_FORM" ]; then SB_CMD=("$@") SB_FORM=cmd; else SB_ARGS+=("$@"); fi
        break ;;
      --dry-run) SB_DRY=1 ;;
      --after | --wrap)
        [ $# -ge 2 ] || usage_error "submit: $a needs a value"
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
          SB_OPTS+=("$name=$2")
          shift
        else SB_OPTS+=("$name"); fi ;;
      -?*)
        for ((i = 1; i < ${#a}; i++)); do
          c=-${a:i:1}
          [ -n "${BATCH_TAKES[$c]+set}" ] ||
            usage_error "submit: unknown option $c$(printf '%s\n' "${!BATCH_TAKES[@]}" | grep -v '^--' | nearest "$c")"
          if [ "${BATCH_TAKES[$c]-0}" = 1 ]; then
            if [ $((i + 1)) -lt ${#a} ]; then val=${a:i+1}
            else [ $# -ge 2 ] || usage_error "submit: $c needs a value"; val=$2; shift; fi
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
script_directives() { common 'BEGIN { printf "%s", directives(ARGV[1]) }' "$1"; }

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
  if [ -n "$name" ] && ! opt_value --job-name ${SB_OPTS[@]+"${SB_OPTS[@]}"}; then SB_OPTS+=("--job-name=$name"); fi
  text=${lines[0]}
  if [ "$n" -gt 1 ]; then
    text='case $SLURM_ARRAY_TASK_ID in'
    for i in "${!lines[@]}"; do text+=" $i) exec sh -c $(shq "${lines[i]}") ;;"; done
    text+=' *) exit 2 ;; esac'
    SB_OPTS+=("--array=0-$((n - 1))")
  fi
  SB_CMD=(sh -c "$text") SB_FORM=cmd
}

cmd_submit() {
  local -a all=() logs=() cmd=() dirs=() opts=()
  local L day root id line rc=0 gpu= a o w= tmp comment=
  case ${1-} in -h | --help) help submit; return 0 ;; esac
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
  case $SB_FORM in
    script)
      [ -f "$SB_SCRIPT" ] || [ ! -f "$root/$SB_SCRIPT" ] || SB_SCRIPT=$root/$SB_SCRIPT
      [ -f "$SB_SCRIPT" ] || die "submit: no such script: $SB_SCRIPT"
      # the script's own options, which those of the command line override
      local -a keep=(${SB_OPTS[@]+"${SB_OPTS[@]}"}) args=(${SB_ARGS[@]+"${SB_ARGS[@]}"})
      local script=$SB_SCRIPT
      read -ra dirs <<<"$(script_directives "$SB_SCRIPT")"
      submit_parse ${dirs[@]+"${dirs[@]}"}
      dirs=(${SB_OPTS[@]+"${SB_OPTS[@]}"})
      SB_OPTS=(${keep[@]+"${keep[@]}"}) SB_ARGS=(${args[@]+"${args[@]}"}) SB_SCRIPT=$script SB_FORM=script ;;
    cmd)
      [ ${#SB_CMD[@]} -gt 0 ] || usage_error "submit: -- needs a command"
      # the job is named for its command, a blank as _, so that the submit line Slurm keeps reads back as its words
      a=${SB_CMD[0]##*/}
      opt_value --job-name ${SB_OPTS[@]+"${SB_OPTS[@]}"} || [ -z "$a" ] || SB_OPTS+=("--job-name=${a//[[:space:]]/_}") ;;
  esac
  all=(${dirs[@]+"${dirs[@]}"} ${SB_OPTS[@]+"${SB_OPTS[@]}"})
  for a in ${all[@]+"${all[@]}"}; do
    o=${a%%=*} o=${o#--}
    [[ $a != --*=* ]] || [ -z "${CONF[submit.values.$o]-}" ] || check_values submit "${CONF[submit.values.$o]}" "${a#*=}"
  done
  # the comment carries the commit, branch, remote and project, and the items given on the command line or in the script
  if opt_value --comment ${all[@]+"${all[@]}"}; then comment=$VALUE; fi
  comment=$(submit_comment "$comment" "$root")
  L=$(logs_dir) day=$L/$(date +%Y-%m-%d)
  # the job's logs go to the day folder unless the options or the script name a file for either stream
  if ! opt_value --output ${all[@]+"${all[@]}"} && ! opt_value --error ${all[@]+"${all[@]}"}; then
    if opt_value --array ${all[@]+"${all[@]}"}; then logs=("--output=$day/%A_%a.out" "--error=$day/%A_%a.err")
    else logs=("--output=$day/%j.out" "--error=$day/%j.err"); fi
  fi
  if [ "$SB_FORM" = cmd ]; then
    gpu=$(conf logs.gpu_seconds)
    SB_OPTS+=("--wrap=${gpu:+sh $(shq "$SLURMCTL_HOME/lib/sampler.sh" "$day" "$gpu") & }exec $(shq "${SB_CMD[@]}")")
  fi
  # the wrap goes last, so that all of the submit line Slurm keeps after --wrap= is its text
  for a in ${SB_OPTS[@]+"${SB_OPTS[@]}"}; do case $a in --comment=*) ;; --wrap=*) w=$a ;; *) opts+=("$a") ;; esac; done
  [ -z "$w" ] || opts+=("$w")
  cmd=(sbatch --parsable "--comment=$comment" ${logs[@]+"${logs[@]}"} ${opts[@]+"${opts[@]}"})
  [ "$SB_FORM" != script ] || cmd+=("$SB_SCRIPT" ${SB_ARGS[@]+"${SB_ARGS[@]}"})
  line=$(quoted "${cmd[@]}")
  [ "$DRY" = 0 ] || printf '%s\n' "$line"
  if [ ${#logs[@]} -gt 0 ] || [ -n "$gpu" ]; then line="mkdir -p $(quoted "$day") && $line"; fi
  case $SB_FORM in script) a=${SB_SCRIPT##*/} ;; cmd) a=${SB_CMD[0]##*/} ;; *) a="a command" ;; esac
  heading "submit ${AGAIN:-$a}"
  folder
  line=$(step "$line") || rc=$?
  id=${line%%$'\n'*} id=${id%%;*}
  [[ ! $id =~ ^[0-9]+$ ]] || printf '%s\n' "$id"
  return $rc
}

cmd_cancel() {
  parse_args cancel "$@"
  local -a ids ok=()
  local id st rc=0 queue i
  mapfile -t ids < <(input_ids)
  [ ${#ids[@]} -gt 0 ] || return 0
  for id in "${ids[@]}"; do valid_id "$id" || usage_error "cancel: not a job id: $id"; done
  # an id the user's queue lacks is an error, and the others are cancelled
  if queue=$(wrap squeue -a -u "$USER" -h -r -o '%i %F %A' </dev/null 2>/dev/null); then
    while IFS=$'\t' read -r st id; do
      if [ "$st" = ok ]; then ok+=("$id"); else say "cancel: no queued job $id$(tr ' ' '\n' <<<"$queue" | sort -u | nearest "$id")"; rc=1; fi
    done < <(printf '%s\n' "${ids[@]}" | awk -v q="$queue" '
      BEGIN { n = split(q, l, "\n"); for (i = 1; i <= n; i++) { split(l[i], f, " "); have[f[1]] = 1; have[f[2]] = 1; have[f[3]] = 1 } }
      { j = $0; sub(/_.*/, "", j); print (($0 in have) || ($0 ~ /_\[/ && (j in have)) ? "ok" : "no") "\t" $0 }')
  else ok=("${ids[@]}"); fi
  [ ${#ok[@]} -gt 0 ] || return $rc
  heading "cancel $(in_words "${ok[@]}")" remove
  for ((i = 0; i < ${#ok[@]}; i += 500)); do step "$(quoted scancel "${ok[@]:i:500}")" || rc=1; done
  printf '%s\n' "${ok[@]}"
  return $rc
}

# task_list STATES: of the JobID|State lines of a job on stdin, the tasks in STATES as an --array list, or - for a
# single job in STATES; nothing when none is
task_list() {
  awk -F'|' -v re="$1" '
    NR == 1 { array = ($1 ~ /_/) }
    { s = $2; sub(/ .*/, "", s) } s !~ re { next }
    !array { if (!dash++) print "-"; next }
    { t = $1; sub(/^[0-9]+_/, "", t); gsub(/[][]/, "", t); sub(/%.*/, "", t); n = split(t, l, ",")
      for (i = 1; i <= n; i++) if (split(l[i], b, "-") == 2) { for (x = b[1]; x <= b[2]; x++) print x } else print l[i] }' |
    sort -u -k1,1n | awk '
      $1 == "-" { dash = 1 } dash { next }
      NR == 1 { a = b = $1; next } $1 == b + 1 { b = $1; next }
      { out = out sep (a == b ? a : a "-" b); sep = ","; a = b = $1 }
      END { if (dash) print "-"; else if (NR && a != "") print out sep (a == b ? a : a "-" b) }'
}

# submit_words LINE: the words of submit, each ended by a NUL byte, that submit again the job of the submit line LINE:
# its options but --parsable, --array, --chdir, the logs of a day folder and the comment items submit writes, then its
# script and -- its arguments, -- CMD for the job text of submit -- CMD, or --wrap=TEXT; fails on another program
submit_words() {
  local line=$1 wrap= has_wrap=0 w k c L rest at n i
  local -a words=() opts=() out=()
  case $line in sbatch\ * | */sbatch\ *) ;; *) return 1 ;; esac
  case " $line" in
    *" --wrap="*) wrap=${line#* --wrap=} line=${line%% --wrap=*} has_wrap=1 ;;
    *" --wrap "*) wrap=${line#* --wrap } line=${line%% --wrap *} has_wrap=1 ;;
  esac
  IFS=$' \t\n' read -r -d '' -a words <<<"$line" || true
  batch_options
  # the options end at the script or --; with --wrap there is no script, and a word no option is the rest of a value
  n=${#words[@]} i=1 at=$n
  while [ $i -lt $n ]; do
    w=${words[i]}
    case $w in
      --) at=$((i + 1)); break ;;
      --*=*) opts+=("$w") ;;
      --?*)
        opts+=("$w")
        if [ "${BATCH_TAKES[$w]-0}" = 1 ] && [ $((i + 1)) -lt $n ]; then i=$((i + 1)); opts+=("${words[i]}"); fi ;;
      -?*)
        opts+=("$w")
        for ((k = 1; k < ${#w}; k++)); do
          c=-${w:k:1}
          [ "${BATCH_TAKES[$c]-0}" = 1 ] || continue
          if [ $((k + 1)) -ge ${#w} ] && [ $((i + 1)) -lt $n ]; then i=$((i + 1)); opts+=("${words[i]}"); fi
          break
        done ;;
      *)
        if [ "$has_wrap" = 1 ] && [ ${#opts[@]} -gt 0 ]; then opts[-1]+=" $w"; else at=$i; break; fi ;;
    esac
    i=$((i + 1))
  done
  submit_parse ${opts[@]+"${opts[@]}"}
  L=$(logs_dir)
  for w in ${SB_OPTS[@]+"${SB_OPTS[@]}"}; do
    case $w in
      --parsable | --array=* | --chdir=*) continue ;;
      --output=* | --error=*)
        rest=${w#*=}
        [[ ${rest#"$L"/} == "$rest" || ! ${rest#"$L"/} =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}/%(j|A_%a)\.(out|err)$ ]] || continue ;;
      --comment=*)
        rest=$(tr , '\n' <<<"${w#*=}" | sed -E '/^((commit|branch|remote|project)=.*)?$/d' | paste -sd,)
        [ -n "$rest" ] || continue
        w=--comment=$rest ;;
    esac
    out+=("$w")
  done
  if [ "$has_wrap" = 1 ]; then
    rest=$wrap
    [[ $wrap != "sh "*"/sampler.sh "* ]] || rest=${wrap#*" & "}
    if [[ $rest == "exec "* ]] && unshq "${rest#exec }"; then out+=(-- "${SHQ_WORDS[@]}"); else out+=("--wrap=$wrap"); fi
  else
    [ "$at" -lt "$n" ] || return 1
    out+=("${words[at]}")
    [ $((at + 1)) -ge "$n" ] || out+=(-- "${words[@]:at+1}")
  fi
  printf '%s\0' "${out[@]}"
}

cmd_resubmit() {
  parse_args resubmit "$@"
  local id all rows rec wd comment line commit head list rc=0
  local -a ids words
  mapfile -t ids < <(input_ids)
  ARGS=()
  for id in ${ids[@]+"${ids[@]}"}; do
    if valid_id "$id"; then ARGS+=("$id"); else say "resubmit: not a job id: $id"; rc=1; fi
  done
  [ ${#ARGS[@]} -gt 0 ] || return $rc
  task_ids
  acct_jobs resubmit "${ARGS[@]}"
  all=$(accounting JobID,State,WorkDir,Comment,SubmitLine -X "${ACCT[@]}") || die "resubmit: sacct failed"
  for id in "${ARGS[@]}"; do
    rows=$(JOB=${id%%_*} awk -F'\t' '{ j = $1; sub(/_.*/, "", j) } j "" == ENVIRON["JOB"] ""' <<<"$all")
    [ -n "$rows" ] || { say "resubmit: no job $id in accounting$(cached jobs | nearest "$id")"; rc=1; continue; }
    rec=${rows%%$'\n'*}
    wd=$(cut -f3 <<<"$rec") comment=$(cut -f4 <<<"$rec") line=$(cut -f5- <<<"$rec")
    line=${line//$'\037'/$'\n'}
    if [[ $id == *_* ]]; then list=${id#*_}
    else list=$(cut -f1,2 <<<"$rows" | tr '\t' '|' | task_list "$(state_regex "$(conf jobs.resubmit)")"); fi
    [ -n "$list" ] || { say "$id: no tasks in $(conf jobs.resubmit)"; continue; }
    words=()
    mapfile -d '' -t words < <(submit_words "$line")
    [ ${#words[@]} -gt 0 ] || { say "$id: cannot read its submit line: $line"; rc=1; continue; }
    commit=$(C=$comment SUBMITTED=$line common 'BEGIN { printf "%s", cget(job_comment(ENVIRON["C"], ENVIRON["SUBMITTED"]), "commit") }')
    head=$(git -C "$wd" rev-parse HEAD 2>/dev/null || true)
    [ -z "$commit" ] || [ -z "$head" ] || [ "$commit" = "$head" ] || say "$id: submitted at ${commit:0:10}; HEAD is now ${head:0:10}"
    (
      cd "$wd" || exit 1
      SB_EXTRA=()
      [ "$list" = - ] || SB_EXTRA=("--array=$list")
      AGAIN="job $id again"
      cmd_submit "${words[@]}"
    ) </dev/null && AT=$wd || rc=1 AT=
  done
  return $rc
}

# acct_jobs WHAT [ID...]: ACCT, sacct's options for the jobs of the ids (status 1 for none), else the user's since --since, or exit 2 naming a date date(1) cannot read
acct_jobs() {
  local since=${OPT[since]:-$(conf jobs.since)} from
  if [ $# -gt 1 ]; then ACCT=(-j "$(printf '%s\n' "${@:2}" | sed -n 's/[._].*//; /^[0-9][0-9]*$/p' | sort -un | paste -sd,)"); [ -n "${ACCT[1]}" ]; return; fi
  from=$(date -d "$since" '+%Y-%m-%dT%H:%M:%S' 2>/dev/null) || usage_error "$1: not a date: $since"
  ACCT=(-u "$USER" -S "$from")
}

# task_ids: in ARGS the job number of one task of an array, as SLURM_JOB_ID, %j and squeue -o %A give it, becomes JOB_TASK,
# the id that the lists print
task_ids() {
  local -A task=()
  local i id raw nums=()
  for i in ${ARGS[@]+"${ARGS[@]}"}; do [[ ! $i =~ ^[0-9]+(\..*)?$ ]] || nums+=("${i%%.*}"); done
  [ ${#nums[@]} -gt 0 ] || return 0
  [ -z "$READS" ] || heading "look up $(in_words "${nums[@]}")"
  while IFS='|' read -r id raw; do
    [[ $id != *_* || -z $raw ]] || [ "${id%%_*}" = "$raw" ] || task[$raw]=$id
  done < <(wrap sacct -X -n -P -j "$(printf '%s\n' "${nums[@]}" | sort -u | paste -sd,)" -o JobID,JobIDRaw </dev/null 2>/dev/null)
  for i in "${!ARGS[@]}"; do
    raw=${ARGS[i]%%.*}
    [ -z "${task[$raw]-}" ] || ARGS[i]=${task[$raw]}${ARGS[i]#"$raw"}
  done
}

# in_words ID...: the jobs in words, for a heading
in_words() {
  case $# in 1) echo "job $1" ;; [2-6]) echo "jobs $*" ;; *) echo "$# jobs" ;; esac
}

# whose: the ids of a list in words, else its project, for a heading
whose() {
  local root
  if [ ${#ARGS[@]} -gt 0 ]; then in_words "${ARGS[@]}"
  elif [ -n "${OPT[all]-}" ]; then echo "every project"
  else root=$(project_root); echo "${root##*/}"; fi
}

# jobs_line LIST: LINE, the calls for the jobs of ARGS, else of this project by their comment or their working folder, or with --all of
# every one, and jobs.awk for list jobs, list tasks or watch. squeue takes those of hidden partitions too (-a), each task by itself (-r)
jobs_line() {
  local s
  local -a vars=("list=$1")
  if [ ${#ARGS[@]} -gt 0 ]; then vars+=("ids=${ARGS[*]}"); elif [ -z "${OPT[all]-}" ]; then vars+=("root=$(project_root)"); fi
  [ -z "${OPT[state]-}" ] || vars+=("state=$(state_words "${OPT[state]}")")
  for s in active failed; do [ "${CONF[jobs.$s]}" = "${DEF[jobs.$s]}" ] || vars+=("$s=$(state_words "$s")"); done
  LINE="{ $(quoted squeue -a -u "$USER" -h -r -o "%F_%K$SEP%T$SEP%P$SEP%j$SEP%V$SEP%S$SEP%M$SEP%N$SEP%r$SEP%Z$SEP%C$SEP%q$SEP%l$SEP%k$SEP%o") || echo squeue failed; "
  LINE+="echo sacct; $(quoted sacct -n -P "--delimiter=$SEP" -X "${ACCT[@]}" \
    -o JobID,State,Partition,JobName,Submit,Start,Elapsed,NodeList,Reason,WorkDir,AllocCPUS,QOS,Timelimit,ReqCPUS,ExitCode,End,Comment,SubmitLine) || echo sacct failed; }"
  LINE+=" | $(program jobs "${vars[@]}") | sort -V"
}

cmd_list_jobs() { list_jobs jobs "$@"; }
cmd_list_tasks() { list_jobs tasks "$@"; }

# list_jobs LIST ARG...: list jobs or list tasks
list_jobs() {
  local list=$1 a LINE
  shift
  parse_args "list $list" "$@"
  task_ids
  for a in ${ARGS[@]+"${ARGS[@]}"}; do valid_id "$a" || usage_error "list $list: not a job id: $a"; done
  acct_jobs "list $list" ${ARGS[@]+"${ARGS[@]}"}
  [ -z "${OPT[state]-}" ] || check_states "list $list" "${OPT[state]}"
  jobs_line "$list"
  if [ "$list" = jobs ] && [ ${#ARGS[@]} -gt 0 ]; then heading "list $(whose)"; else heading "list the $list of $(whose)"; fi
  listed "$list" "$LINE"
}

# cmd_watch: the record of list tasks of each task that is in another state than at the last look, until all have ended; a task that
# neither squeue nor sacct shows at a look keeps its state; the first look has its line, and a comment says when the next ones come
cmd_watch() {
  parse_args watch "$@"
  local LINE rows row id seconds ended first=1 HEADED=1 rc=0
  local -a new found
  local -A states=()
  mapfile -t ARGS < <(input_ids)
  [ ${#ARGS[@]} -gt 0 ] || return 0
  task_ids
  for id in "${ARGS[@]}"; do valid_id "$id" || usage_error "watch: not a job id: $id"; done
  acct_jobs watch "${ARGS[@]}"
  ended=$(state_regex ended) seconds=${CONF[watch.seconds]:-${DEF[watch.seconds]}}
  jobs_line watch
  heading "watch $(whose)"
  { rows=$(KEPT=/dev/fd/9; listed watch "$LINE" 9>&1 >&8 8>&-) || rc=1; } 8>&1
  while :; do
    new=()
    while IFS=$'\t' read -r id row _; do
      [ -z "$id" ] || [ "${states[$id]-}" = "$row" ] || { states[$id]=$row; new+=("$id"); }
    done <<<"$rows"
    [ ${#states[@]} -gt 0 ] || return 1
    [ -n "$first" ] || [ ${#new[@]} -eq 0 ] || IDS="${new[*]}" awk -F'\t' 'BEGIN { n = split(ENVIRON["IDS"], a, " "); for (i = 1; i <= n; i++) new[a[i]] = 1 } $1 in new' <<<"$rows" | show watch
    printf '%s\n' "${states[@]}" | grep -vE "$ended" >/dev/null || break
    if [ -n "$first" ]; then
      # the ids that nothing holds are named, and the next looks go without them
      found=()
      for id in "${ARGS[@]}"; do for row in "${!states[@]}"; do case $row in "$id" | "$id"_*) found+=("$id"); break ;; esac; done; done
      ARGS=("${found[@]}") first=
      acct_jobs watch "${ARGS[@]}"
      jobs_line look
      heading "look again every $seconds s"
      shut_echo
    fi
    sleep "$seconds"
    rows=$(run_line "$LINE" </dev/null) || true
  done
  [ $rc = 0 ] && ! printf '%s\n' "${states[@]}" | grep -vx COMPLETED >/dev/null
}

# job_settings ID: KEY TAB VALUE for each setting of a job, as list settings has them
job_settings() {
  { echo "$1"; wrap scontrol show job -o "$1" </dev/null 2>/dev/null || true; } | LC_ALL=C awk -f "$LIB/common.awk" -f "$LIB/settings.awk" | cut -f2-
}

cmd_list_settings() {
  parse_args "list settings" "$@"
  local id line='{ '
  local -a vars=()
  for id in ${ARGS[@]+"${ARGS[@]}"}; do valid_id "$id" || usage_error "list settings: not a job id: $id"; done
  if [ ${#ARGS[@]} -gt 0 ]; then vars=("ids=${ARGS[*]}")
  else
    heading "find the queued jobs of $(id=$(project_root); echo "${id##*/}")"
    mapfile -t ARGS < <(asked "$(quoted squeue -a -u "$USER" -h -r -o "%F$SEP%Z$SEP%k") | $(program queue fields=1 "root=$(project_root)") | sort -nu" </dev/null)
    [ ${#ARGS[@]} -gt 0 ] || return 0
  fi
  for id in "${ARGS[@]}"; do line+="echo $(quoted "$id"); $(quoted scontrol show job -o "$id"); "; done
  heading "list the settings of $(whose)"
  listed settings "$line} | $(program settings ${vars[@]+"${vars[@]}"})"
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

# update_one ID KEY=VALUE...: change the settings of one job that differ from what it has, and print each changed one; with
# WHOLE set the others are handed to scontrol too, for a site that asks for one of them, such as a time limit, each time
update_one() {
  local id=$1 kv k v out bad=0
  local -A now=()
  shift
  local -a change=() applied=() words=("$@")
  while IFS=$'\t' read -r k v; do [[ $v != *\\* ]] || v=$(tsv_unesc "$v"); now[$k]=$v; done < <(job_settings "$id")
  [ ${#now[@]} -gt 0 ] || { say "update: no job $id$(cached jobs | nearest "$id")"; return 1; }
  for kv; do same_value "${kv%%=*}" "${now[${kv%%=*}]-}" "${kv#*=}" || change+=("$kv"); done
  [ ${#change[@]} -gt 0 ] || return 0
  [ -n "${WHOLE-}" ] || words=("${change[@]}")
  a=$(printf '%s, ' "${words[@]%%=*}")
  heading "change ${a%, }"
  if out=$(step "$(quoted scontrol update "JobId=$id" "${words[@]}")" </dev/null 2>&1); then applied=("${change[@]}")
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
  local a id k v rc=0 i refreshed=0 WHOLE=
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
    WHOLE=1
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
        (shut_echo; CACHED=settings; cmd_list_settings "$id") </dev/null >/dev/null 2>&1 || true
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
