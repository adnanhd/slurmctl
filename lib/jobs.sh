# jobs.sh: submitting, recording, listing and acting on jobs.

# legacy_dirs: the folders of logs.legacy, one per line, ~ expanded
legacy_dirs() {
  local dir
  for dir in $(conf logs.legacy); do
    case $dir in "~" | "~/"*) dir=$HOME${dir#"~"} ;; esac
    [ ! -d "$dir" ] || printf '%s\n' "$dir"
  done
}

# history_records FILE: the jobs of an older history file, one JSON object per line, as records of the record file
history_records() {
  local key here project
  key=$(basename "$1" .slurm.log) here=$(project_root)
  # the file is named for its project's path with / as -; a job's script under that path gives the path back
  project=$(awk -v k="$key" -v here="$here" '
    function key(d) { gsub(/\//, "-", d); return d }
    BEGIN { if (key(here) == k) { print here; exit } }
    { i = index($0, "\"script\":\"/"); if (!i) next
      d = substr($0, i + 10); sub(/".*/, "", d)
      while (sub(/\/[^\/]*$/, "", d) && d != "") if (key(d) == k) { print d; exit } }' "$1")
  awk -v cluster="$(cluster_name)" -v project="$project" '
    function get(key,   i, rest, out, c) {
      i = index($0, "\"" key "\":\""); if (!i) return ""
      rest = substr($0, i + length(key) + 4); out = ""
      while (rest != "") {
        c = substr(rest, 1, 1)
        if (c == "\\") { out = out substr(rest, 2, 1); rest = substr(rest, 3) }
        else if (c == "\"") break
        else { out = out c; rest = substr(rest, 2) }
      }
      return out
    }
    function q(s) { if (s ~ /^[A-Za-z0-9_.\/=:,@%+-]+$/) return s; gsub(/\047/, "\047\\\047\047", s); return "\047" s "\047" }
    function esc(s) { gsub(/\\/, "\\\\", s); gsub(/\t/, "\\t", s); return s }
    {
      id = get("job_id"); if (id !~ /^[0-9]+$/) next
      script = get("script"); created = get("created")
      argv = (script == "wrap" || script == "" ? "" : q(script))
      n = split(get("args"), a, " "); for (i = 1; i <= n; i++) argv = argv (argv == "" ? "" : " ") q(a[i])
      wd = project; if (wd == "" && script ~ /^\//) { wd = script; sub(/\/[^\/]*$/, "", wd) }
      print id "\t" cluster "\t" substr(created, 1, 10) " " substr(created, 12, 5) "\t" esc(project) "\t" esc(wd) "\t" \
        get("commit") "\t" esc(get("branch")) "\t" esc(get("repo")) "\t" esc(get("out_path")) "\t" esc(get("err_path")) "\t" esc(argv)
    }' "$1"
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
  local new rc=0
  [ ! -t 0 ] || return 0
  new=$(awk -F'\t' -v jobs="$JOBS" '
    BEGIN { while ((getline l < jobs) > 0) { split(l, f, "\t"); have[f[1] "\t" f[2]] = 1 } }
    NF != 11 || $1 !~ /^[0-9]+$/ { print "add jobs: line " NR " is not a job record" > "/dev/stderr"; bad = 1; next }
    !(($1 "\t" $2) in have) && !seen[$1 "\t" $2]++
    END { exit bad }') || rc=1
  [ -n "$new" ] || return $rc
  [ "$DRY" = 1 ] || jobs_add <<<"$new"
  printf '%s\n' "$new"
  return $rc
}
