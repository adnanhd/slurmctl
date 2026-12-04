# core.sh: settings, records, the command table, option parsing, help, completion and output of slurmctl.

SPEC=$SLURMCTL_HOME/lib/spec.tsv
DEFAULTS=$SLURMCTL_HOME/lib/defaults.toml
CONFIG_DIR=${SLURMCTL_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/slurmctl}
DATA_DIR=${SLURMCTL_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/slurmctl}
STATE_DIR=${SLURMCTL_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/slurmctl}
JOBS=$STATE_DIR/.jobs.tsv
JOBS_HEADER=$'id\tcluster\tsubmitted\tproject\tworkdir\tcommit\tbranch\tremote\tout\terr\targv'
TAB=$'\t'
DRY=0
declare -A CONF=() ORIGIN=() OPT=()
ARGS=()
JOB_ARGS=()

say() { printf 'slurmctl: %s\n' "$*" >&2; }
die() { say "$*"; exit 1; }
usage_error() { say "$*"; exit 2; }

# toml_read FILE: section.key TAB value for each key of the TOML subset the settings use
toml_read() {
  awk '
    /^[ \t]*(#|$)/ { next }
    /^[ \t]*\[/ { s = $0; gsub(/^[ \t]*\[|\][ \t]*(#.*)?$/, "", s); next }
    {
      eq = index($0, "=")
      if (!eq) { printf "%s:%d: not a key = value line\n", FILENAME, NR > "/dev/stderr"; bad = 1; exit }
      k = substr($0, 1, eq - 1); v = substr($0, eq + 1)
      gsub(/^[ \t]+|[ \t]+$/, "", k); sub(/^[ \t]+/, "", v)
      if (v ~ /^"/) { v = substr(v, 2); sub(/"[ \t]*(#.*)?$/, "", v); gsub(/\\"/, "\"", v) }
      else sub(/[ \t]*(#.*)?$/, "", v)
      print (s == "" ? "" : s ".") k "\t" v
    }
    END { exit bad }' "$1"
}

load_config() {
  local f k v text
  for f in "$DEFAULTS" "$CONFIG_DIR/config.toml" "$DATA_DIR/config.toml"; do
    [ -f "$f" ] || continue
    text=$(toml_read "$f") || exit 2
    while IFS=$'\t' read -r k v; do
      [ -n "$k" ] || continue
      CONF[$k]=$v ORIGIN[$k]=$f
    done <<<"$text"
  done
}

conf() { printf '%s' "${CONF[$1]-}"; }
# conf_list KEY: the key's comma- or space-separated values, one per line
conf_list() { local v=${CONF[$1]-}; [ -z "$v" ] || printf '%s\n' ${v//,/ }; }

# path_of KEY: the key's path with ~ expanded; a relative path starts in the state folder
path_of() {
  local p
  p=$(conf "$1")
  [ -n "$p" ] || return 0
  case $p in "~" | "~/"*) p=$HOME${p#"~"} ;; /*) ;; *) p=$STATE_DIR/$p ;; esac
  printf '%s' "$p"
}

# tsv_esc VALUE: the value with backslash, tab, newline, carriage return and other control bytes escaped
tsv_esc() {
  local s=$1 out= c i
  s=${s//\\/\\\\} s=${s//$'\t'/\\t} s=${s//$'\n'/\\n} s=${s//$'\r'/\\r}
  if [[ $s == *[[:cntrl:]]* ]]; then
    for ((i = 0; i < ${#s}; i++)); do
      c=${s:i:1}
      [[ $c != [[:cntrl:]] ]] || printf -v c '\\x%02x' "'$c"
      out+=$c
    done
    s=$out
  fi
  printf '%s' "$s"
}

# tsv_unesc FIELD: the field with its escapes undone; any other backslash sequence is an error
tsv_unesc() {
  local s=$1 rest=$1
  while [[ $rest == *\\* ]]; do
    rest=${rest#*\\}
    case $rest in
      [\\tnr]*) rest=${rest:1} ;;
      x[0-9a-fA-F][0-9a-fA-F]*) rest=${rest:3} ;;
      *) die "bad escape in field: $s" ;;
    esac
  done
  printf '%b' "$s"
}

# record FIELD...: the fields as one record, each escaped
record() {
  local f out= sep=
  for f; do
    if [[ $f == *[[:cntrl:]\\]* ]]; then f=$(tsv_esc "$f"); fi
    out+=$sep$f sep=$'\t'
  done
  printf '%s\n' "$out"
}

# split_record RECORD: FIELDS, the fields of a record, empty ones kept and still escaped
split_record() { IFS=$'\x1f' read -r -a FIELDS <<<"${1//$TAB/$'\x1f'}"; }

# shq WORD...: the words quoted for sh and joined by spaces; eval "words=($line)" reads them back
shq() {
  local w out= sep=
  for w; do
    if [[ $w =~ ^[A-Za-z0-9_./=:,@%+-]+$ ]]; then out+=$sep$w; else out+="$sep'${w//\'/\'\\\'\'}'"; fi
    sep=' '
  done
  printf '%s\n' "$out"
}

# input_ids: the ids in ARGS, or else the first field of each record on stdin
input_ids() {
  if [ ${#ARGS[@]} -gt 0 ]; then printf '%s\n' "${ARGS[@]}"; return; fi
  [ ! -t 0 ] || return 0
  local l
  while IFS=$'\t' read -r l _; do
    [ -n "$l" ] || continue
    [[ $l != *\\* ]] || l=$(tsv_unesc "$l")
    printf '%s\n' "$l"
  done
}

valid_id() { [[ $1 =~ ^[0-9]+(_([0-9]+|\[[0-9,%-]+\]))?$ ]]; }

project_root() { git rev-parse --show-toplevel 2>/dev/null || pwd -P; }

cluster_name() {
  [ -n "${CLUSTER-}" ] || CLUSTER=$(scontrol show config 2>/dev/null | awk '$1 == "ClusterName" { print $3; exit }')
  printf '%s' "$CLUSTER"
}

# state_regex STATES: an anchored regex for comma-separated state names and the groups of the jobs settings
state_regex() {
  local s out= sep= group
  for s in ${1//,/ }; do
    group=$(conf "jobs.${s,,}")
    if [[ $group =~ ^[A-Z_,]+$ ]]; then s=$group; else s=${s^^}; fi
    out+=$sep${s//,/|} sep='|'
  done
  printf '^(%s)' "$out"
}

# jobs_records: the records of the record file, without its header
jobs_records() { [ -f "$JOBS" ] && tail -n +2 "$JOBS" || true; }

# jobs_add: merge the records on stdin into the record file, sorted by id; a recorded job keeps its record
jobs_add() {
  mkdir -p "$STATE_DIR"
  local tmp
  # the lock lives beside the record file, on the filesystem the login nodes share
  exec 9>>"$JOBS.lock"
  flock 9
  tmp=$(mktemp "$JOBS.XXXXXX")
  if { printf '%s\n' "$JOBS_HEADER"; { jobs_records; cat; } | sort -s -u -t $'\t' -k1,1n -k2,2; } >"$tmp"; then
    mv "$tmp" "$JOBS"
  else
    rm -f "$tmp"
    die "cannot write $JOBS"
  fi
  exec 9>&-
}

# spec_options COMMAND: SPELLING TAB NAME TAB TAKES_VALUE for each option the command's synopsis lists
spec_options() {
  awk -F'\t' -v cmd="$1" '
    $1 == "cmd" && $2 == cmd {
      s = $3
      while (match(s, /\[-[-A-Za-z]+( [A-Z][A-Z]*)?\]/)) {
        tok = substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH)
        split(tok, p, " "); want[p[1]] = 1
      }
    }
    $1 == "opt" { n = split($2, sp, " "); for (i = 1; i <= n; i++) line[sp[i]] = $0 }
    END {
      for (w in want) {
        if (!(w in line)) { print "spec: " cmd " lists " w ", which no opt line has" > "/dev/stderr"; exit 2 }
        split(line[w], f, "\t"); n = split(f[2], sp, " "); name = sp[n]; sub(/^-+/, "", name)
        for (i = 1; i <= n; i++) print sp[i] "\t" name "\t" (f[3] != "")
      }
    }' "$SPEC"
}

# parse_args COMMAND ARG...: OPT[name] for each option the command's synopsis lists, the rest in ARGS
parse_args() {
  local cmd=$1 sp name takes
  shift
  local -A names=() values=()
  while IFS=$'\t' read -r sp name takes; do names[$sp]=$name values[$sp]=$takes; done < <(spec_options "$cmd")
  OPT=() ARGS=()
  while [ $# -gt 0 ]; do
    case $1 in
      --) shift; ARGS+=("$@"); break ;;
      -j | --job) [ $# -ge 2 ] || usage_error "$cmd: $1 needs a job id"; ARGS+=("$2"); shift ;;
      --*=*)
        sp=${1%%=*}
        [ "${values[$sp]-}" = 1 ] || usage_error "$cmd: unknown option $1"
        OPT[${names[$sp]}]=${1#*=} ;;
      -?*)
        [ -n "${names[$1]-}" ] || usage_error "$cmd: unknown option $1"
        if [ "${values[$1]}" = 1 ]; then
          [ $# -ge 2 ] || usage_error "$cmd: $1 needs a value"
          OPT[${names[$1]}]=$2
          shift
        else
          OPT[${names[$1]}]=1
        fi ;;
      *) ARGS+=("$1") ;;
    esac
    shift
  done
  ARGS+=(${JOB_ARGS[@]+"${JOB_ARGS[@]}"})
  [ "${OPT[dry-run]-}" = 1 ] && DRY=1
  return 0
}

help() {
  awk -F'\t' -v col=42 '
    function line(l, d) { if (length(l) < col) printf "%-*s%s\n", col, l, d; else printf "%s\n%*s%s\n", l, col, "", d }
    $1 == "about" { printf "slurmctl [OPTION...] COMMAND ...\n\n%s\n", $2 }
    $1 == "group" { printf "\n%s:\n", $2 }
    $1 == "cmd" { line("  " $2 ($3 == "" ? "" : " " $3), $4) }
    $1 == "opt" {
      if (!opts++) printf "\nOptions:\n"
      n = split($2, sp, " "); l = (sp[1] ~ /^--/ ? "     " : "  ") $2
      if ($3 != "") l = l (sp[n] ~ /^--/ ? "=" : " ") $3
      line(l, $4)
    }
    END { printf "\nSee the slurmctl(1) man page for details.\n" }' "$SPEC"
}

version() {
  if [ -f "$SLURMCTL_HOME/VERSION" ]; then cat "$SLURMCTL_HOME/VERSION"
  else git -C "$SLURMCTL_HOME" describe --always --dirty 2>/dev/null || echo unknown; fi
}

# man_page TEMPLATE: the man page, its commands, options and settings filled in from the spec and the defaults
man_page() {
  local cmds opts settings
  cmds=$(awk -F'\t' '
    function m(s) { gsub(/\\/, "\\\\", s); gsub(/-/, "\\-", s); return s }
    $1 == "group" { printf ".SS \"%s\"\n", $2 }
    $1 == "cmd" { printf ".TP\n.B slurmctl %s\\fR %s\n%s\n", m($2), m($3), m($4) }' "$SPEC")
  opts=$(awk -F'\t' '
    function m(s) { gsub(/\\/, "\\\\", s); gsub(/-/, "\\-", s); return s }
    $1 == "opt" { n = split($2, sp, " "); s = ""
      for (i = 1; i <= n; i++) s = s (i > 1 ? ", " : "") "\\fB" m(sp[i]) "\\fR"
      if ($3 != "") s = s " \\fI" $3 "\\fR"
      printf ".TP\n%s\n%s\n", s, m($4) }' "$SPEC")
  settings=$(awk '
    function m(s) { gsub(/\\/, "\\\\", s); gsub(/-/, "\\-", s); return s }
    NR <= 3 { next }
    /^\[/ { sec = $0; gsub(/[][]/, "", sec); next }
    /^#/ { sub(/^# ?/, ""); text = text (text == "" ? "" : " ") $0; next }
    /=/ { k = $0; sub(/[ \t]*=.*/, "", k); v = $0; sub(/^[^=]*=[ \t]*/, "", v)
          printf ".TP\n.B %s.%s\n%sDefault: %s.\n", m(sec), m(k), (text == "" ? "" : m(text) "\n"), m(v); text = "" }
    /^$/ { text = "" }' "$DEFAULTS")
  CMDS=$cmds OPTS=$opts SETTINGS=$settings awk '
    $0 == ".\\\" @commands" { print ENVIRON["CMDS"]; next }
    $0 == ".\\\" @options" { print ENVIRON["OPTS"]; next }
    $0 == ".\\\" @settings" { print ENVIRON["SETTINGS"]; next }
    { print }' "$1"
}

# output HEADER...: records on stdin to stdout; on a terminal aligned under a header, states colored
output() {
  if [ ! -t 1 ]; then cat; return; fi
  local head
  head=$(IFS=$'\t'; printf '%s' "$*")
  awk -F'\t' -v head="$head" -v color="$([ -z "${NO_COLOR-}" ] && echo 1)" '
    function paint(s) {
      if (color != 1) return s
      if (s ~ /^(COMPLETED|idle)$/) return "\033[32m" s "\033[0m"
      if (s ~ /^(RUNNING|mixed|COMPLETING)/) return "\033[33m" s "\033[0m"
      if (s ~ /^(PENDING|allocated|REQUEUED)/) return "\033[34m" s "\033[0m"
      if (s ~ /^(FAILED|TIMEOUT|OUT_OF_MEMORY|NODE_FAIL|BOOT_FAIL|DEADLINE|CANCELLED|PREEMPTED|drain|down|fail)|-(low|spike)/) return "\033[31m" s "\033[0m"
      return s
    }
    BEGIN { n = split(head, h, "\t"); for (i = 1; i <= n; i++) w[i] = length(h[i]) }
    { rows[NR] = $0; for (i = 1; i <= NF; i++) if (length($i) > w[i]) w[i] = length($i); if (NF > n) n = NF }
    END {
      if (!NR) exit
      for (i = 1; i <= n; i++) printf "%s%-*s", (i > 1 ? "  " : ""), (i < n ? w[i] : 0), h[i]
      printf "\n"
      for (r = 1; r <= NR; r++) {
        m = split(rows[r], f, "\t")
        for (i = 1; i <= m; i++) {
          pad = (i < m ? w[i] - length(f[i]) : 0)
          printf "%s%s%*s", (i > 1 ? "  " : ""), paint(f[i]), pad, ""
        }
        printf "\n"
      }
    }'
}

# complete_words WORD...: the candidates for the last word after `slurmctl`; exit status 3 asks for file names
complete_words() {
  local -a w=("$@")
  local n=$((${#w[@]} - 1)) i=0 cur verb key prev meta takes
  [ $n -ge 0 ] || return 0
  cur=${w[n]}
  while [ $i -lt $n ]; do
    case ${w[i]} in -C | -j | --job) i=$((i + 2)) ;; -*) i=$((i + 1)) ;; *) break ;; esac
  done
  if [ $i -ge $n ]; then
    case $cur in
      -*) printf '%s\n' -h --help -V --version -n --dry-run -C ;;
      *) awk -F'\t' '$1 == "cmd" { split($2, c, " "); print c[1] }' "$SPEC" | sort -u ;;
    esac | complete_filter "$cur"
    return 0
  fi
  verb=${w[i]} i=$((i + 1))
  if awk -F'\t' -v v="$verb" '$1 == "cmd" && $2 ~ ("^" v " ") { f = 1 } END { exit !f }' "$SPEC"; then
    if [ $i -ge $n ]; then
      awk -F'\t' -v v="$verb" '$1 == "cmd" && $2 ~ ("^" v " ") { split($2, c, " "); print c[2] }' "$SPEC" | complete_filter "$cur"
      return 0
    fi
    key="$verb ${w[i]}" i=$((i + 1))
  else
    key=$verb
  fi
  if [ "$key" = submit ]; then
    # the options of the batch command and the values of submit.values; after -- or a script, files
    batch_options
    takes=
    while [ $i -lt $n ]; do
      prev=${w[i]} takes=
      case $prev in
        --) return 3 ;;
        --*=* | -) ;;
        -*) [ "${BATCH_TAKES[$prev]-0}" != 1 ] || { takes=${BATCH_LONG[$prev]}; i=$((i + 1)); } ;;
        *) return 3 ;;
      esac
      i=$((i + 1))
    done
    if [ $i -gt $n ]; then meta=$takes prev=
    else case $cur in --*=*) meta=${cur%%=*} prev=$meta= ;; -*) meta= prev= ;; *) return 3 ;; esac; fi
    if [ -n "$meta" ]; then
      meta=$(conf "submit.values.${meta#--}")
      [ -n "$meta" ] || return 3
      "$SLURMCTL_SELF" list "$meta" 2>/dev/null | cut -f1 | sed "s|^|$prev|" | complete_filter "$cur"
      return 0
    fi
    { for prev in "${!BATCH_TAKES[@]}"; do
        case $prev in --*) if [ "${BATCH_TAKES[$prev]}" = 1 ]; then echo "$prev="; else echo "$prev"; fi ;; esac
      done; echo --dry-run; } | sort | complete_filter "$cur"
    return 0
  fi
  if [ $n -gt $i ]; then
    prev=${w[n - 1]}
    takes=$(spec_options "$key" | awk -F'\t' -v p="$prev" '$1 == p { print $3 }')
    if [ "$takes" = 1 ]; then
      meta=$(awk -F'\t' -v p="$prev" '$1 == "opt" && (" " $2 " ") ~ (" " p " ") { print $3 }' "$SPEC")
      complete_values "$meta" "$cur"
      return
    fi
  fi
  case $cur in -*) spec_options "$key" | cut -f1 | complete_filter "$cur"; return 0 ;; esac
  case $key in
    "list nodes") complete_values NODE "$cur" ;;
    "list allocation") complete_values ACCOUNT "$cur" ;;
    "remove leftovers") return 3 ;;
    "list logs" | cat | "pack logs") complete_values LOG "$cur" ;;
    "update job")
      if [ $n -le $i ]; then complete_values ID "$cur"; else complete_keys "$cur"; fi ;;
    "list jobs" | "list tasks" | "list settings" | "list usage" | cancel | resubmit) complete_values ID "$cur" ;;
  esac
}

complete_filter() { awk -v p="$1" 'index($0, p) == 1'; }

# complete_values METAVAR WORD: the values of a metavar that start with WORD; 3 for file names
complete_values() {
  case $1 in
    DIR | PATH) return 3 ;;
    STATE) { conf_list jobs.ended; conf_list jobs.active; printf '%s\n' active ended failed; } | sort -u ;;
    NODESTATE) sinfo -h -o '%T' 2>/dev/null | sort -u ;;
    PART) "$SLURMCTL_SELF" list partitions 2>/dev/null | cut -f1 ;;
    ACCOUNT) "$SLURMCTL_SELF" list accounts 2>/dev/null | cut -f1 ;;
    NODE) sinfo -h -N -o '%N' 2>/dev/null | sort -u ;;
    LOG) "$SLURMCTL_SELF" list logs 2>/dev/null | cut -f1 ;;
    ID) { squeue -u "$USER" -h -o '%i' 2>/dev/null; jobs_records | tail -n 50 | cut -f1; } | sort -u ;;
  esac | complete_filter "$2"
}

# complete_keys WORD: KEY= for each key update job changes, or KEY=VALUE once the key is typed
complete_keys() {
  local k=${1%%=*} source
  if [[ $1 != *=* ]]; then
    conf_list update.keys | sed 's/$/=/' | complete_filter "$1"
    return 0
  fi
  source=$(conf "update.values.$k")
  [ -n "$source" ] || return 0
  "$SLURMCTL_SELF" list "$source" 2>/dev/null | cut -f1 | sed "s/^/$k=/" | complete_filter "$1"
}

cmd_list_config() {
  parse_args "list config" "$@"
  local k
  {
    for k in "${!CONF[@]}"; do record "$k" "${CONF[$k]}" "${ORIGIN[$k]}"; done
    record dirs.config "$CONFIG_DIR" "${SLURMCTL_CONFIG_DIR:+SLURMCTL_CONFIG_DIR}"
    record dirs.data "$DATA_DIR" "${SLURMCTL_DATA_DIR:+SLURMCTL_DATA_DIR}"
    record dirs.state "$STATE_DIR" "${SLURMCTL_STATE_DIR:+SLURMCTL_STATE_DIR}"
  } | sort | output KEY VALUE ORIGIN
}

# Old command names and the commands that replaced them, for the error a caller of an old name gets.
REPLACED="history:list jobs|status:list jobs ID, list usage ID|util:list usage ID|nodes:list nodes|info:list nodes|jobs:list jobs|usage:list allocation|tail:cat ID|head:cat ID|less:cat ID|watch:cat -f ID|errors:cat ID.err|clean:list leftovers|clear:list leftovers|pop:list jobs|health:list config"

# command_key VERB [KIND]: the spec's name of the command, VERB KIND or VERB; nothing when there is none
command_key() {
  awk -F'\t' -v v="$1" -v k="${2-}" '
    $1 == "cmd" && $2 == v " " k { two = $2 }
    $1 == "cmd" && $2 == v { one = $2 }
    END { if (two != "") print two; else if (one != "") print one }' "$SPEC"
}

main() {
  local verb key a
  while [ $# -gt 0 ]; do
    case $1 in
      -h | --help) help; exit 0 ;;
      -V | --version) version; exit 0 ;;
      -n | --dry-run) DRY=1 ;;
      -C) [ $# -ge 2 ] || usage_error "-C needs a folder"; cd "$2" || usage_error "-C $2: no such folder"; shift ;;
      -j | --job) [ $# -ge 2 ] || usage_error "$1 needs a job id"; JOB_ARGS+=("$2"); shift ;;
      -*) usage_error "unknown option $1" ;;
      *) break ;;
    esac
    shift
  done
  [ $# -gt 0 ] || { help >&2; exit 2; }
  verb=$1
  shift
  if [ "$verb" != submit ] && [ "$verb" != complete ]; then
    for a in "$@"; do case $a in -h | --help) help; exit 0 ;; --) break ;; esac; done
  fi
  load_config
  case $verb in
    complete) [ "${1-}" != -- ] || shift; complete_words "$@"; exit ;;
    help) help; exit 0 ;;
    # older callers: a bare update refreshed recorded states, which are now read live; throttle [-j] ID N
    update) [ $# -gt 0 ] || exit 0 ;;
    throttle)
      local -a pos=()
      local id=${JOB_ARGS[0]-}
      while [ $# -gt 0 ]; do case $1 in -j | --job) id=${2-}; shift ;; *) pos+=("$1") ;; esac; shift; done
      [ -n "$id" ] || [ ${#pos[@]} -ne 2 ] || { id=${pos[0]}; pos=("${pos[1]}"); }
      [ -n "$id" ] && [ ${#pos[@]} -eq 1 ] || usage_error "throttle: use: slurmctl update job ID ArrayTaskThrottle=N"
      JOB_ARGS=()
      set -- job "$id" "ArrayTaskThrottle=${pos[0]}"
      verb=update ;;
  esac
  key=$(command_key "$verb" "${1-}")
  if [ -z "$key" ]; then
    a=$(awk -F'\t' -v v="$verb" '$1 == "cmd" && $2 ~ ("^" v " ") { split($2, c, " "); printf "%s%s", s, c[2]; s = ", " }' "$SPEC")
    [ -z "$a" ] || usage_error "$verb: give a kind: $a"
    a=$(tr '|' '\n' <<<"$REPLACED" | awk -F: -v v="$verb" '$1 == v { print $2 }')
    [ -z "$a" ] || usage_error "$verb: no such command; use: slurmctl $a"
    usage_error "$verb: no such command; see slurmctl --help"
  fi
  [ "$key" = "$verb" ] || shift
  "cmd_${key// /_}" "$@"
}
