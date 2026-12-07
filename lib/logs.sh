# logs.sh: the logs of jobs, plain in day folders or packed in month images, and the files of the older layout.

DAY_GLOB='[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
MONTH_GLOB='[0-9][0-9][0-9][0-9]-[0-9][0-9].sqfs'

logs_dir() { path_of logs.dir; }

# plain_logs DIR: NAME plain SIZE MODIFIED PATH for each log in the day folders of DIR; a folder or log the packer
# removes during the walk is left out
plain_logs() {
  [ -d "$1" ] || return 0
  find "$1" -ignore_readdir_race -mindepth 2 -maxdepth 2 -type f -printf '%h\t%f\tplain\t%s\t%TY-%Tm-%Td %TH:%TM\t%p\n' |
    awk -F'\t' '{ d = $1; sub(/.*\//, "", d) } d ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ { print substr($0, length($1) + 2) }' |
    sort
}

# packed_logs DIR: NAME packed SIZE MODIFIED IMAGE:PATH for each log in the month images of DIR
packed_logs() {
  local img
  for img in "$1"/$MONTH_GLOB; do
    [ -f "$img" ] || continue
    unsquashfs -lls "$img" 2>/dev/null | IMG=$img awk '
      $1 ~ /^-/ { p = $NF; sub(/^squashfs-root\//, "", p); n = split(p, q, "/")
                  print q[n] "\tpacked\t" $3 "\t" $4 " " $5 "\t" ENVIRON["IMG"] ":" p }' | sort
  done
}

# once: the log records on stdin, a log listed both plain and packed, as one the packer moved while they were read,
# only the first time
once() {
  awk -F'\t' '{ k = $5; if ($2 == "packed") sub(/.*\.sqfs:/, "", k); else { n = split(k, p, "/"); k = p[n - 1] "/" p[n] } }
              !seen[k]++'
}

# log_filter ID...: the log records on stdin that belong to a job, task or stream id, all with no ids
log_filter() {
  [ $# -gt 0 ] || { cat; return; }
  IDS="$*" awk -F'\t' '
    BEGIN { n = split(ENVIRON["IDS"], a, " ") }
    { for (i = 1; i <= n; i++) if ($1 "" == a[i] "" || index($1, a[i] ".") == 1 || (a[i] ~ /^[0-9]+$/ && index($1, a[i] "_") == 1)) { print; next } }'
}

cmd_list_logs() {
  parse_args "list logs" "$@"
  local L rows a rc=0
  L=$(logs_dir)
  rows=$({ plain_logs "$L"; [ -n "${OPT[plain]-}" ] || packed_logs "$L"; } | once | log_filter ${ARGS[@]+"${ARGS[@]}"})
  printf '%s' "${rows:+$rows$'\n'}" | output NAME KIND SIZE MODIFIED PATH
  # an id without logs is an error; one whose logs --plain leaves out is not
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    log_filter "$a" <<<"$rows" | grep -q . && continue
    [ -z "${OPT[plain]-}" ] || ! packed_logs "$L" | log_filter "$a" | grep -q . || continue
    say "list logs: no logs of $a$({ cached jobs; cached logs; } | sort -u | nearest "$a")"
    rc=1
  done
  return $rc
}

# expand_pattern PATTERN JOB TASK: an output file pattern of the batch command as a glob: its text and the job's values
# matched as written, the other specifiers as *
expand_pattern() {
  P=$1 J=$2 T=$3 LC_ALL=C awk 'function lit(s) { gsub(/[][\\*?(]/, "\\\\&", s); return s }
    BEGIN {
      p = ENVIRON["P"]
      while (p != "") {
        if (substr(p, 1, 2) == "%%") { o = o "%"; n = 2 }
        else if (match(p, /^%[0-9]*[a-zA-Z]/)) {
          s = substr(p, 2, RLENGTH - 1); n = RLENGTH
          o = o (s == "A" || s == "j" ? lit(ENVIRON["J"]) : s == "u" ? lit(ENVIRON["USER"]) : \
                 s == "a" && ENVIRON["T"] != "" ? lit(ENVIRON["T"]) : "*")
        } else { o = o lit(substr(p, 1, 1)); n = 1 }
        p = substr(p, n + 1)
      }
      printf "%s", o
    }'
}

# all_logs: the records of every log, plain and packed, read once per run
all_logs() {
  [ -n "${ALL_LOGS+set}" ] || ALL_LOGS=$({ plain_logs "$(logs_dir)"; packed_logs "$(logs_dir)"; } | once)
  [ -z "$ALL_LOGS" ] || printf '%s\n' "$ALL_LOGS"
}

# job_logs ID: each log of a job, task or stream id (ID, ID_TASK, ID.out, ID_TASK.err), packed ones as IMAGE:PATH
job_logs() {
  local id=$1 job task= stream= rec out err p
  local -a pats=()
  job=${id%%[._]*}
  case $id in *.*) stream=${id#*.} ;; esac
  case ${id%%.*} in *_*) task=${id%%.*} task=${task#*_} ;; esac
  rec=$(jobs_records | JOB=$job awk -F'\t' '$1 "" == ENVIRON["JOB"] "" { r = $0 } END { if (r != "") print r }')
  if [ -n "$rec" ]; then
    split_record "$rec"
    out=$(tsv_unesc "${FIELDS[8]-}") err=$(tsv_unesc "${FIELDS[9]-}")
    case $stream in
      "") pats=("$out"); [ "$err" = "$out" ] || pats+=("$err") ;;
      out) pats=("$out") ;;
      err) pats=("$err") ;;
    esac
    for p in ${pats[@]+"${pats[@]}"}; do [ -z "$p" ] || compgen -G "$(expand_pattern "$p" "$job" "$task")"; done | grep . && return 0
  fi
  all_logs | log_filter "$id" | cut -f5 | grep . && return 0
  scontrol show job -o "$id" 2>/dev/null | tr ' ' '\n' | STREAM=$stream awk -F= '
    BEGIN { s = ENVIRON["STREAM"] }
    ($1 == "StdOut" && s != "err") || ($1 == "StdErr" && s != "out") { if (!seen[$2]++) print $2 }' |
    while IFS= read -r p; do [ ! -f "$p" ] || printf '%s\n' "$p"; done
}

# print_log PATH: a plain log, or a packed IMAGE:PATH extracted into a temporary folder; a log of a day folder that
# the packer moved into its month's image after it was listed is read from there
print_log() {
  case $1 in
    *.sqfs:*)
      local tmp rc=0
      tmp=$(mktemp -d)
      unsquashfs -no-progress -f -d "$tmp/r" "${1%%.sqfs:*}.sqfs" "${1#*.sqfs:}" >/dev/null 2>&1 &&
        cat "$tmp/r/${1#*.sqfs:}" || rc=1
      rm -rf "$tmp"
      [ "$rc" = 0 ] || say "cannot extract $1"
      return $rc ;;
    *)
      local L err day=${1%/*}
      { err=$(cat -- "$1" 2>&1 >&3); } 3>&1 && return 0
      L=$(logs_dir)
      case $day in "$L"/$DAY_GLOB) [ -e "$1" ] || { print_log "$L/${day:${#L}+1:7}.sqfs:${1#"$L"/}"; return; } ;; esac
      printf '%s\n' "$err" >&2
      return 1 ;;
  esac
}

cmd_cat() {
  parse_args cat "$@"
  local id f rc=0 n
  local -a files=()
  while IFS= read -r id <&3; do
    n=${#files[@]}
    mapfile -t -O "$n" files < <(job_logs "$id" </dev/null)
    [ "${#files[@]}" -gt "$n" ] || { say "cat: no logs of $id$({ cached jobs; cached logs; } | sort -u | nearest "$id")"; rc=1; }
  done 3< <(input_ids)
  [ "${#files[@]}" -gt 0 ] || return $rc
  if [ -n "${OPT[follow]-}" ]; then
    for f in "${files[@]}"; do [[ $f != *.sqfs:* ]] || die "cat -f: $f is packed; its job has ended"; done
    exec tail -n +1 -F -- "${files[@]}"
  fi
  for f in "${files[@]}"; do
    [ "${#files[@]}" -eq 1 ] || printf '==> %s <==\n' "$f" >&2
    print_log "$f" || rc=1
  done
  return $rc
}

cmd_pack_logs() {
  parse_args "pack logs" "$@"
  local L id plain rc=0
  local -a ids keep=()
  L=$(logs_dir)
  mapfile -t ids < <(input_ids | sed 's/[._].*//' | sort -un)
  [ "${#ids[@]}" -gt 0 ] || return 0
  if [ -n "${SLURM_JOB_ID-}" ]; then pack_run "$L" "${ids[@]}"; return; fi
  # an id without plain logs is an error, and the others are packed
  plain=$(plain_logs "$L" | cut -f1 | sed 's/[._].*//' | sort -u)
  for id in "${ids[@]}"; do
    if grep -qxF -- "$id" <<<"$plain"; then keep+=("$id"); else say "pack logs: no plain logs of $id$(nearest "$id" <<<"$plain")"; rc=1; fi
  done
  [ ${#keep[@]} -eq 0 ] || pack_submit "$L" "${keep[@]}" || rc=1
  return $rc
}

# pack_submit DIR ID...: submit the packer as a job that runs pack logs ID...; one such job runs at a time
pack_submit() {
  local L=$1 day v fd rc=0
  shift
  day=$L/$(date +%Y-%m-%d)
  local -a cmd=(sbatch --parsable "--job-name=$(conf pack.name)" --dependency=singleton)
  for v in time mem partition; do [ -z "$(conf "pack.$v")" ] || cmd+=("--$v=$(conf "pack.$v")"); done
  cmd+=(-o "$day/%j.out" -e "$day/%j.err" "--wrap=exec $(shq "$SLURMCTL_SELF" pack logs "$@")")
  if [ "$DRY" = 1 ]; then shq "${cmd[@]}"; return; fi
  mkdir -p "$L"
  hold "$L/.days.lock" "$L" -s
  fd=$HELD
  mkdir -p "$day"
  "${cmd[@]}" | cut -d';' -f1 || rc=$?
  exec {fd}>&-
  return $rc
}

# pack_run DIR ID...: fold the plain logs of the ended jobs among IDs into the month images of DIR
pack_run() {
  local L=$1 active plan month img new stage day keep fd n=0
  shift
  command -v mksquashfs >/dev/null && command -v unsquashfs >/dev/null ||
    die "pack logs: mksquashfs and unsquashfs are not installed on $(hostname)"
  [ "$DRY" = 1 ] || { exec 8>>"$L/.lock"; flock -n 8 || die "pack logs: another packer holds $L/.lock"; }
  # a queued job may still write its logs, and its day folder must stay until it starts
  active=$(squeue -u "$USER" -h -o '%F %V') || die "pack logs: squeue failed; nothing packed"
  local days=("$L"/$DAY_GLOB)
  [ -d "${days[0]}" ] || return 0
  plan=$(find "${days[@]}" -maxdepth 1 -type f -printf '%h\t%f\t%s\n' |
    WANT="$*" awk -F'\t' -v active="$active" '
      BEGIN { n = split(ENVIRON["WANT"], w, " "); for (i = 1; i <= n; i++) ok[w[i]] = 1
              n = split(active, a, "\n"); for (i = 1; i <= n; i++) { split(a[i], f, " "); delete ok[f[1]] } }
      { job = $2; sub(/[._].*/, "", job); if (!(job in ok)) next
        day = $1; sub(/.*\//, "", day); print substr(day, 1, 7) "\t" day "\t" $2 "\t" $3 }' | sort)
  [ -n "$plan" ] || return 0
  for month in $(cut -f1 <<<"$plan" | sort -u); do
    img=$L/$month.sqfs
    if [ "$DRY" = 1 ]; then
      IMG=$img awk -F'\t' -v m="$month" '$1 == m { print $3 "\t" ENVIRON["IMG"] }' <<<"$plan"
      continue
    fi
    stage=$L/.stage/$month
    rm -rf "$stage"
    awk -F'\t' -v m="$month" '$1 == m { print $2 "\t" $3 }' <<<"$plan" | while IFS=$'\t' read -r day f; do
      mkdir -p "$stage/$day" && ln "$L/$day/$f" "$stage/$day/$f"
    done
    # mksquashfs appends to a copy of the image, which takes the image's place once it holds every log, so that a
    # reader sees the old image or the new one; it keeps its recovery file in HOME while it writes
    new=$L/.$month.sqfs.new
    rm -f "$new"
    if [ -f "$img" ]; then
      cp --reflink=auto -- "$img" "$new" || { rm -rf "$new" "$stage"; die "pack logs: cannot copy $img; nothing removed"; }
    fi
    (cd "$stage" && HOME=$stage mksquashfs "$stage"/$DAY_GLOB "$new" -keep-as-directory $(conf pack.options) >/dev/null) ||
      { rm -rf "$new" "$stage"; die "pack logs: mksquashfs failed on $img; nothing removed"; }
    if ! unsquashfs -lls "$new" | PLAN=$(awk -F'\t' -v m="$month" '$1 == m { print $3 "\t" $4 }' <<<"$plan") awk '
        $1 ~ /^-/ { p = $NF; sub(/.*\//, "", p); have[p "\t" $3] = 1 }
        END { n = split(ENVIRON["PLAN"], l, "\n"); for (i = 1; i <= n; i++) if (!(l[i] in have)) { print "missing " l[i] > "/dev/stderr"; bad = 1 }; exit bad }'; then
      rm -rf "$new" "$stage"
      die "pack logs: $img lacks files it should hold; nothing removed"
    fi
    mv -f "$new" "$img" || { rm -rf "$new" "$stage"; die "pack logs: cannot replace $img; nothing removed"; }
    awk -F'\t' -v m="$month" '$1 == m { print $2 "\t" $3 }' <<<"$plan" | while IFS=$'\t' read -r day f; do
      rm -f "$L/$day/$f" && printf '%s\t%s\n' "$f" "$img"
    done
    rm -rf "$stage"
    n=$((n + $(grep -c "^$month	" <<<"$plan")))
  done
  [ "$DRY" = 0 ] || return 0
  rmdir "$L/.stage" 2>/dev/null || true
  # an emptied day folder goes unless it is today, or a queued job was submitted that day or logs into it by its
  # record; a submit holds the lock of the day folders from making its folder until its job is recorded, so the
  # queue read under the lock holds each job that may log into one
  hold "$L/.days.lock" "$L"
  fd=$HELD
  if active=$(squeue -u "$USER" -h -o '%F %V'); then
    keep=$(date +%Y-%m-%d; awk '{ print substr($2, 1, 10) }' <<<"$active"
      jobs_records | ACTIVE=$active REC_L=$(tsv_esc "$L") awk -F'\t' '
        BEGIN { n = split(ENVIRON["ACTIVE"], a, "\n"); for (i = 1; i <= n; i++) { split(a[i], f, " "); q[f[1]] = 1 }
                l = ENVIRON["REC_L"] "/" }
        ($1 in q) { for (i = 9; i <= 10; i++) if (index($i, l) == 1) { d = substr($i, length(l) + 1); sub(/\/.*/, "", d); print d } }')
    for day in "${days[@]}"; do
      grep -qxF "${day##*/}" <<<"$keep" || rmdir "$day" 2>/dev/null || true
    done
  else
    say "pack logs: squeue failed; no day folder removed"
  fi
  exec {fd}>&-
  say "packed $n logs"
  retain "$L"
}

# retain DIR: delete the oldest month images beyond logs.keep_months months or logs.keep_logs logs; the newest stays
retain() {
  local months logs cutoff img total=0 c
  local -a imgs=("$1"/$MONTH_GLOB) counts=()
  [ -f "${imgs[0]}" ] || return 0
  months=$(conf logs.keep_months) logs=$(conf logs.keep_logs)
  if [ -n "$months" ]; then
    [ "$months" -ge 1 ] || months=1
    cutoff=$(date -d "$(date +%Y-%m-15) -$((months - 1)) months" +%Y-%m)
    while [ "${#imgs[@]}" -gt 1 ] && [[ $(basename "${imgs[0]}" .sqfs) < $cutoff ]]; do
      rm -f "${imgs[0]}" && say "deleted ${imgs[0]}: older than $months months"
      imgs=("${imgs[@]:1}")
    done
  fi
  [ -n "$logs" ] || return 0
  for img in "${imgs[@]}"; do
    c=$(unsquashfs -lls "$img" | grep -c '^-' || true)
    counts+=("$c") total=$((total + c))
  done
  while [ "${#imgs[@]}" -gt 1 ] && [ "$total" -gt "$logs" ]; do
    rm -f "${imgs[0]}" && say "deleted ${imgs[0]}: more than $logs logs"
    total=$((total - counts[0]))
    imgs=("${imgs[@]:1}") counts=("${counts[@]:1}")
  done
}

# leftovers: PATH KIND SIZE MODIFIED for each file of the older layout in the folders of logs.legacy; a file another
# run removes during the walk is left out
leftovers() {
  local dir
  for dir in $(conf logs.legacy); do
    case $dir in "~" | "~/"*) dir=$HOME${dir#"~"} ;; esac
    [ -d "$dir" ] || continue
    find "$dir" -ignore_readdir_race -mindepth 1 -maxdepth 1 -type f -printf '%p\t%f\t%s\t%TY-%Tm-%Td %TH:%TM\n'
  done | awk -F'\t' -v OFS='\t' '
    $2 ~ /\.slurm\.log$/ { k = "history" }
    $2 ~ /^\.slurmctl_gpu_wrapper_[0-9]+\.sh$/ { k = "wrapper" }
    $2 ~ /^[0-9]+(_[0-9]+)*_gpu\.csv$/ { k = "gpu" }
    $2 ~ /^[0-9]+(_[0-9]+)?\.(out|err)$/ { k = "log" }
    k != "" { print $1, k, $3, $4; k = "" }' | sort
}

cmd_list_leftovers() {
  parse_args "list leftovers" "$@"
  leftovers | output PATH KIND SIZE MODIFIED
}

cmd_remove_leftovers() {
  parse_args "remove leftovers" "$@"
  local p kind err n=0 rc=0
  local -A known=()
  while IFS=$'\t' read -r p kind _; do known[$p]=$kind; done < <(leftovers)
  while IFS= read -r p; do
    kind=${known[$p]-}
    if [ -z "$kind" ]; then say "remove leftovers: not a leftover: $p$(printf '%s\n' "${!known[@]}" | nearest "$p")"; rc=1; continue; fi
    if [ "$kind" = history ] && history_records "$p" | cut -f1,2 | grep -vxFf <(jobs_records | cut -f1,2) | grep -q .; then
      say "$p: holds jobs the record file lacks; add them first: slurmctl list history | slurmctl add jobs"
      rc=1
      continue
    fi
    # a leftover that another run removed meanwhile is no leftover, as for a run after it
    if [ "$DRY" = 0 ] && ! err=$(rm -- "$p" 2>&1); then
      if [ -e "$p" ] || [ -L "$p" ]; then say "$err"; else say "remove leftovers: not a leftover: $p"; fi
      rc=1
      continue
    fi
    record "$p" "$kind"
    n=$((n + 1))
  done < <(input_ids)
  [ "$n" = 0 ] || say "$([ "$DRY" = 1 ] && echo would remove || echo removed) $n files"
  return $rc
}
