# logs.sh: the logs of jobs where Slurm says they are, and the day folders that pack logs folds into weekly or monthly images.

DAY_GLOB='[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
IMAGE_GLOBS=('[0-9][0-9][0-9][0-9]-[0-9][0-9].sqfs' '[0-9][0-9][0-9][0-9]-W[0-9][0-9].sqfs')

logs_dir() { path_of logs.dir; }

# images DIR: each image of DIR, one per line
images() {
  local g f
  for g in "${IMAGE_GLOBS[@]}"; do for f in "$1"/$g; do [ ! -f "$f" ] || printf '%s\n' "$f"; done; done
}

# plain_logs DIR: NAME plain SIZE MODIFIED PATH for each file in the day folders of DIR; a folder or file the packer
# removes during the walk is left out
plain_logs() {
  [ -d "$1" ] || return 0
  find "$1" -ignore_readdir_race -mindepth 2 -maxdepth 2 -type f -printf '%h\t%f\tplain\t%s\t%TY-%Tm-%Td %TH:%TM\t%p\n' |
    awk -F'\t' '{ d = $1; sub(/.*\//, "", d) } d ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ { print substr($0, length($1) + 2) }' |
    sort
}

# packed_logs DIR: NAME packed SIZE MODIFIED IMAGE:DAY/NAME for each file in the images of DIR, DAY_N if packed again
packed_logs() {
  local img
  images "$1" | while IFS= read -r img; do
    unsquashfs -lln "$img" 2>/dev/null </dev/null | IMG=$img awk -v OFS='\t' '$1 ~ /^-/ && (i = index($0, " squashfs-root/")) {
      p = substr($0, i + 15); n = p; sub(/.*\//, "", n); print n, "packed", $3, $4 " " $5, ENVIRON["IMG"] ":" p }'
  done | sort
}

# once: the records on stdin, a file the packer moved while they were read, listed plain and packed, only the first time
once() {
  awk -F'\t' '{ k = $5; sub(/.*\.sqfs:/, "", k); n = split(k, p, "/"); k = p[n - 1] "/" p[n]; sub(/_[0-9]+\//, "/", k) } !seen[k]++'
}

# log_filter ID...: the records on stdin that belong to a job, task or stream id, all with no ids
log_filter() {
  [ $# -gt 0 ] || { cat; return; }
  IDS="$*" awk -F'\t' '
    BEGIN { n = split(ENVIRON["IDS"], a, " ") }
    { for (i = 1; i <= n; i++) if ($1 "" == a[i] "" || index($1, a[i] ".") == 1 || (a[i] ~ /^[0-9]+$/ && index($1, a[i] "_") == 1)) { print; next } }'
}

# all_logs: the records of every file of the day folders and images, read once per run
all_logs() {
  [ -n "${ALL_LOGS+set}" ] || ALL_LOGS=$({ plain_logs "$(logs_dir)"; packed_logs "$(logs_dir)"; } | once)
  [ -z "$ALL_LOGS" ] || printf '%s\n' "$ALL_LOGS"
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
    squeue -u "$USER" -h -r -O "JobArrayID:$TAB,JobID:$TAB,NodeList:$TAB,STDOUT:$TAB,STDERR:$TAB" </dev/null |
      sed 's/^/Q\t/' || say "squeue failed; the logs of queued jobs are read from accounting"
    sacct -X -n -P "--delimiter=$TAB" "${ACCT[@]}" -o "JobID,JobIDRaw,State,End,JobName,NodeList,WorkDir,Comment${std:+,StdOut,StdErr},SubmitLine" \
      </dev/null | sacct_join | sed 's/^/A\t/' || say "sacct failed; logs are missing"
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

# log_files STREAMS [plain]: ID.STREAM TAB plain|packed TAB SIZE TAB MODIFIED TAB PATH TAB STATE TAB END TAB ID for each
# file of a line of log_streams, \001 matched as any text, plain or else, but with plain, packed from a day folder
log_files() {
  local streams=$1 only=${2-} L map stats packed= p
  [ -n "$streams" ] || return 0
  L=$(logs_dir)
  map=$(cut -f5 <<<"$streams" | sort -u | while IFS= read -r p; do
      if [[ $p != *$'\001'* ]]; then printf '%s\t%s\n' "$p" "$p"; continue; fi
      { compgen -G "$(glob_of "$p")" || true; } | P=$p awk -v OFS='\t' '{ print ENVIRON["P"], $0 }'
    done)
  # the plain files are read before the images, which the packer replaces before it removes what it took in, and the
  # images only for a file of the logs folder not found plain
  stats=$([ -z "$map" ] || cut -f2 <<<"$map" | sort -u | tr '\n' '\0' |
    xargs -0 -r sh -c 'exec find "$@" -maxdepth 0 -type f -printf "%p\t%s\t%TY-%Tm-%Td %TH:%TM\n" 2>/dev/null' sh) || true
  [ -n "$only" ] || [ -z "$(cut -f2 <<<"$map" | L=$L awk 'index($0, ENVIRON["L"] "/") == 1' | grep -vxF -f <(cut -f1 <<<"$stats"))" ] ||
    packed=$(packed_logs "$L")
  { [ -z "$map" ] || sed 's/^/M\t/' <<<"$map"
    [ -z "$stats" ] || sed 's/^/S\t/' <<<"$stats"
    [ -z "$packed" ] || sed 's/^/I\t/' <<<"$packed"
    sed 's/^/R\t/' <<<"$streams"; } | L=$L LC_ALL=C awk -F'\t' -v OFS='\t' '
    $1 == "M" { mp[$2, ++nm[$2]] = $3; next }
    $1 == "S" { size[$2] = $3; mod[$2] = $4; next }
    $1 == "I" { k = $6; sub(/.*\.sqfs:/, "", k); sub(/_[0-9]+\//, "/", k); if (!(k in pk)) pk[k] = $4 "\t" $5 "\t" $6; next }
    {
      key = $2 "." $5; p = $6; hit = 0; r = substr(p, length(ENVIRON["L"]) + 2)
      for (k = 1; k <= nm[p]; k++) if ((f = mp[p, k]) in size) { print key, "plain", size[f], mod[f], f, $3, $4, $2; hit = 1 }
      if (!hit && index(p, ENVIRON["L"] "/") == 1 && (r in pk)) print key, "packed", pk[r], $3, $4, $2
    }'
}

cmd_list_logs() {
  parse_args "list logs" "$@"
  local rows a rc=0
  acct_jobs "list logs" ${ARGS[@]+"${ARGS[@]}"} || true # log_streams runs in a subshell, where a bad date would not stop this command
  rows=$(log_files "$(log_streams ${ARGS[@]+"${ARGS[@]}"})" ${OPT[plain]:+plain} | log_filter ${ARGS[@]+"${ARGS[@]}"} |
    awk -F'\t' -v OFS='\t' '!seen[$5]++ { print $1, $2, $3, $4, $5 }' | sort -s -t "$TAB" -k1,1V)
  printf '%s' "${rows:+$rows$'\n'}" | output ID KIND SIZE MODIFIED PATH
  # an id without logs is an error; one whose logs --plain leaves out is not
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    [ -z "$(log_filter "$a" <<<"$rows")" ] || continue
    [ -z "${OPT[plain]-}" ] || [ -z "$(log_files "$(log_streams "$a")" | log_filter "$a")" ] || continue
    say "list logs: no logs of $a$({ cached jobs; cached logs; } | sort -u | nearest "$a")"
    rc=1
  done
  return $rc
}

# print_log PATH: a plain log, or a packed IMAGE:ENTRY extracted into a temporary folder; a plain log that the packer
# took into an image after it was listed is read from there
print_log() {
  case $1 in
    *.sqfs:*)
      local tmp rc=0
      tmp=$(mktemp -d)
      # unsquashfs reads the entry as a pattern, in which a backslash quotes the byte after it
      unsquashfs -no-progress -f -d "$tmp/r" "${1%%.sqfs:*}.sqfs" "$(sed 's/[][\\*?()!+@|]/\\&/g' <<<"${1#*.sqfs:}")" \
        >/dev/null 2>&1 </dev/null && cat "$tmp/r/${1#*.sqfs:}" || rc=1
      rm -rf "$tmp"
      [ "$rc" = 0 ] || say "cannot extract $1"
      return $rc ;;
    *)
      local err p
      { err=$(cat -- "$1" 2>&1 >&3); } 3>&1 && return 0
      if [ ! -e "$1" ]; then
        p=$(log_files "$(printf 'x\t-\t-\tout\t%s' "$1")" | awk -F'\t' '$2 == "packed" && !n++ { print $5 }')
        [ -z "$p" ] || { print_log "$p"; return; }
      fi
      printf '%s\n' "$err" >&2
      return 1 ;;
  esac
}

cmd_cat() {
  parse_args cat "$@"
  local id f rc=0 n recs
  local -a ids=() files=()
  mapfile -t ids < <(input_ids)
  [ "${#ids[@]}" -gt 0 ] || return 0
  recs=$(log_files "$(log_streams "${ids[@]}")")
  for id in "${ids[@]}"; do
    n=${#files[@]}
    mapfile -t -O "$n" files < <(log_filter "$id" <<<"$recs" | awk -F'\t' '$5 != "" && !seen[$5]++ { print $5 }')
    # else a file of the day folders or images named for the id, such as its GPU samples
    [ "${#files[@]}" -gt "$n" ] || mapfile -t -O "$n" files < <(all_logs | log_filter "$id" | cut -f5)
    [ "${#files[@]}" -gt "$n" ] || { say "cat: no logs of $id$({ cached jobs; cached logs; } | sort -u | nearest "$id")"; rc=1; }
  done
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
  local L period id here plain rc=0
  local -a ids keep=()
  period=${OPT[period]:-$(conf pack.period)}
  case $period in week | month) ;; *) usage_error "pack logs: no period $period$(printf '%s\n' week month | nearest "$period")" ;; esac
  L=$(logs_dir)
  mapfile -t ids < <(input_ids | sed 's/[._].*//' | sort -un)
  [ "${#ids[@]}" -gt 0 ] || return 0
  if [ -n "${SLURM_JOB_ID-}" ]; then pack_run "$L" "$period" "${ids[@]}"; return; fi
  # an id without plain logs is an error, and one whose plain logs are all outside the day folders is left as it is
  here=$(plain_logs "$L" | cut -f1 | sed 's/[._].*//' | sort -u)
  plain=$({ log_files "$(log_streams "${ids[@]}")" plain | cut -f8; printf '%s\n' "$here"; } | sed 's/[._].*//' | sort -u)
  for id in "${ids[@]}"; do
    if grep -qxF -- "$id" <<<"$here"; then keep+=("$id")
    elif ! grep -qxF -- "$id" <<<"$plain"; then say "pack logs: no plain logs of $id$(nearest "$id" <<<"$plain")"; rc=1; fi
  done
  [ ${#keep[@]} -eq 0 ] || pack_submit "$period" "${keep[@]}" || rc=1
  return $rc
}

# pack_submit PERIOD ID...: submit the packer, a job that runs pack logs --period PERIOD ID..., one at a time
pack_submit() {
  local v
  local -a opts=("--job-name=$(conf pack.name)" --dependency=singleton)
  for v in time mem partition; do [ -z "$(conf "pack.$v")" ] || opts+=("--$v=$(conf "pack.$v")"); done
  cmd_submit "${opts[@]}" "--wrap=exec $(shq "$SLURMCTL_SELF" pack logs --period "$@")"
}

# queued: JOB TAB SUBMITTED TAB OUT TAB ERR for each job of the user's queue, OUT and ERR its patterns
queued() { squeue -u "$USER" -h -O "JobArrayID:$TAB,SubmitTime:$TAB,STDOUT:$TAB,STDERR:$TAB" </dev/null; }

# pack_run DIR PERIOD ID...: fold the files of the day folders of DIR named for the jobs IDS not queued into the image
# of the week or month of their day, as DAY/NAME, then remove them and the day folders they emptied
pack_run() {
  local L=$1 period=$2 queue plan key img stage new files day keep fd
  shift 2
  command -v mksquashfs >/dev/null && command -v unsquashfs >/dev/null ||
    die "pack logs: mksquashfs and unsquashfs are not installed on $(hostname)"
  [ "$DRY" = 1 ] || { mkdir -p "$L"; exec 8>>"$L/.lock"; flock -n 8 || die "pack logs: another packer holds $L/.lock"; }
  # a job of the queue may still write its logs; KEY DAY NAME SIZE of each file, KEY the week or month of its day
  queue=$(queued) || die "pack logs: squeue failed; nothing packed"
  plan=$(plain_logs "$L" | QUEUE=$queue JOBS=" $* " PERIOD=$period awk -F'\t' -v OFS='\t' '
    BEGIN { n = split(ENVIRON["QUEUE"], q, "\n"); for (i = 1; i <= n; i++) { sub(/[_\t].*/, "", q[i]); busy[q[i]] = 1 } }
    { j = $1; sub(/[._].*/, "", j) } !index(ENVIRON["JOBS"], " " j " ") || (j in busy) { next }
    { d = $5; sub(/\/[^\/]*$/, "", d); sub(/.*\//, "", d); k = substr(d, 1, 7) }
    ENVIRON["PERIOD"] == "week" { if (!(d in wk)) { c = "date -d " d " +%G-W%V"; c | getline wk[d]; close(c) }; k = wk[d] }
    { print k, d, $1, $3 }')
  [ -n "$plan" ] || return 0
  for key in $(cut -f1 <<<"$plan" | sort -u); do
    img=$L/$key.sqfs stage=$L/.stage/$key new=$L/.$key.sqfs.new
    files=$(awk -F'\t' -v k="$key" '$1 == k { print $2 "/" $3 }' <<<"$plan")
    if [ "$DRY" = 0 ]; then
      rm -rf "$stage" "$new" && mkdir -p "$stage" && (cd "$L" && xargs -d '\n' cp -l --parents -t "$stage" --) <<<"$files" ||
        { rm -rf "$stage"; die "pack logs: cannot stage the logs for $img; nothing removed"; }
      # mksquashfs appends to a copy of the image, which takes the image's place once it holds every log, so that a
      # reader sees the old image or the new one; it keeps its recovery file in HOME while it writes
      [ ! -f "$img" ] || cp --reflink=auto -- "$img" "$new" || { rm -rf "$new" "$stage"; die "pack logs: cannot copy $img; nothing removed"; }
      (cd "$stage" && HOME=$stage mksquashfs "$stage"/$DAY_GLOB "$new" -keep-as-directory $(conf pack.options) >/dev/null </dev/null) ||
        { rm -rf "$new" "$stage"; die "pack logs: mksquashfs failed on $img; nothing removed"; }
      unsquashfs -lln "$new" </dev/null | PLAN=$(awk -F'\t' -v k="$key" '$1 == k { print $3 "\t" $4 }' <<<"$plan") awk '
        $1 ~ /^-/ { p = $0; sub(/.*\//, "", p); have[p "\t" $3] = 1 }
        END { n = split(ENVIRON["PLAN"], l, "\n"); for (i = 1; i <= n; i++) if (!(l[i] in have)) { print "missing " l[i] > "/dev/stderr"; bad = 1 }; exit bad }' ||
        { rm -rf "$new" "$stage"; die "pack logs: $img lacks files it should hold; nothing removed"; }
      mv -f "$new" "$img" || { rm -rf "$new" "$stage"; die "pack logs: cannot replace $img; nothing removed"; }
      (cd "$L" && xargs -d '\n' rm -f --) <<<"$files" || true
      rm -rf "$stage"
    fi
    IMG=$img awk '{ sub(/.*\//, ""); print $0 "\t" ENVIRON["IMG"] }' <<<"$files"
  done
  [ "$DRY" = 0 ] || return 0
  rmdir "$L/.stage" 2>/dev/null || true
  # an emptied day folder goes unless it is today, or a job of the queue was submitted that day or logs into it; a
  # submit holds the lock of the day folders from making its folder until its job is queued
  hold "$L/.days.lock" "$L"
  fd=$HELD
  if queue=$(queued); then
    keep=$(date +%Y-%m-%d; L=$L awk -F'\t' '{ print substr($2, 1, 10)
      for (i = 3; i <= 4; i++) if (index($i, ENVIRON["L"] "/") == 1) { d = substr($i, length(ENVIRON["L"]) + 2); sub(/\/.*/, "", d); print d } }' <<<"$queue")
    for day in "$L"/$DAY_GLOB; do [ ! -d "$day" ] || grep -qxF "${day##*/}" <<<"$keep" || rmdir "$day" 2>/dev/null || true; done
  else
    say "pack logs: squeue failed; no day folder removed"
  fi
  exec {fd}>&-
  say "packed $(wc -l <<<"$plan") logs"
  retain "$L"
}

# image_start IMAGE: the first day of the month or ISO week of an image
image_start() {
  local n=${1##*/} y
  n=${n%.sqfs} y=${n%-W*}
  if [[ $n == *-W* ]]; then date -d "$y-01-04 -$(($(date -d "$y-01-04" +%u) - 1)) days +$(((10#${n#*-W} - 1) * 7)) days" +%F
  else printf '%s-01\n' "$n"; fi
}

# retain DIR: delete the oldest images beyond logs.keep_months months or logs.keep_logs logs; the newest stays
retain() {
  local months logs cutoff img total=0 c
  local -a imgs=() counts=()
  mapfile -t imgs < <(images "$1" | while IFS= read -r img; do printf '%s\t%s\n' "$(image_start "$img")" "$img"; done | sort | cut -f2-)
  [ "${#imgs[@]}" -gt 0 ] || return 0
  months=$(conf logs.keep_months) logs=$(conf logs.keep_logs)
  if [ -n "$months" ]; then
    [ "$months" -ge 1 ] || months=1
    # an image goes once it ends before the oldest month kept, as it does when it starts more than six days before it
    cutoff=$(date -d "$(date -d "$(date +%Y-%m-15) -$((months - 1)) months" +%Y-%m-01) -6 days" +%F)
    while [ "${#imgs[@]}" -gt 1 ] && [[ $(image_start "${imgs[0]}") < $cutoff ]]; do
      rm -f "${imgs[0]}" && say "deleted ${imgs[0]}: older than $months months"
      imgs=("${imgs[@]:1}")
    done
  fi
  [ -n "$logs" ] || return 0
  for img in "${imgs[@]}"; do
    c=$(unsquashfs -lln "$img" </dev/null | grep -c '^-' || true)
    counts+=("$c") total=$((total + c))
  done
  while [ "${#imgs[@]}" -gt 1 ] && [ "$total" -gt "$logs" ]; do
    rm -f "${imgs[0]}" && say "deleted ${imgs[0]}: more than $logs logs"
    total=$((total - counts[0]))
    imgs=("${imgs[@]:1}") counts=("${counts[@]:1}")
  done
}
