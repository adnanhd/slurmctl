# core.sh: settings, records, the command table, option parsing, help, completion and output of slurmctl.

SPEC=$SLURMCTL_HOME/lib/spec.tsv
DEFAULTS=$SLURMCTL_HOME/lib/defaults.toml
CONFIG_DIR=${SLURMCTL_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/slurmctl}
DATA_DIR=${SLURMCTL_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/slurmctl}
STATE_DIR=${SLURMCTL_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/slurmctl}
if [ -n "${SLURMCTL_CACHE_DIR:-}" ]; then CACHE_DIR=$SLURMCTL_CACHE_DIR CACHE_ORIGIN=SLURMCTL_CACHE_DIR
elif [[ ${SDMR_CACHE_HOME-} == /* ]]; then CACHE_DIR=$SDMR_CACHE_HOME/slurmctl CACHE_ORIGIN=sdmr
else CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/slurmctl CACHE_ORIGIN=; fi
TAB=$'\t'
DRY=0
declare -A CONF=() ORIGIN=() DEF=() OPT=()
ARGS=()
CACHED=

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
      [ "$f" != "$DEFAULTS" ] || DEF[$k]=$v
      CONF[$k]=$v ORIGIN[$k]=$f
    done <<<"$text"
  done
  for k in "${!CONF[@]}"; do [ "${ORIGIN[$k]}" = "$DEFAULTS" ] || check_setting "$k"; done
}

# check_setting KEY: exit 2 unless a setting of the user is one of the defaults, a number where the default is one,
# or a key of submit.values (an option of the batch command, once submit has cached them) or of update.values (a
# key of update.keys) whose value is a list kind
check_setting() {
  local k=$1 v=${CONF[$1]} at="${ORIGIN[$1]}: $1" opt
  case $k in
    submit.values.* | update.values.*)
      opt=${k#*.values.}
      if [[ $k == update.* ]]; then
        conf_list update.keys | grep -xF -- "$opt" >/dev/null || usage_error "$at: $opt is not in update.keys$(conf_list update.keys | nearest "$opt")"
      elif [ -s "$CACHE_DIR/options.tsv" ]; then
        cached options | sed -n 's/^--//p' | grep -xF -- "$opt" >/dev/null ||
          usage_error "$at: the batch command has no --$opt$(cached options | sed -n 's/^--//p' | nearest "$opt")"
      fi
      list_kinds | grep -xF -- "$v" >/dev/null || usage_error "$at: no list $v$(list_kinds | nearest "$v")" ;;
    *)
      [ -n "${DEF[$k]+set}" ] || usage_error "$at: no such setting$(printf '%s\n' "${!DEF[@]}" | nearest "$k")"
      [[ ! ${DEF[$k]} =~ ^[0-9.]+$ ]] || [[ $v =~ ^([0-9]+(\.[0-9]*)?)?$ ]] || usage_error "$at: not a number: $v" ;;
  esac
}

list_kinds() { awk -F'\t' '$1 == "cmd" && $2 ~ /^list / { print substr($2, 6) }' "$SPEC"; }

# closest WORD: the line on stdin nearest to WORD in edit distance, case aside
closest() {
  WORD=$1 awk '
    BEGIN { w = ENVIRON["WORD"] }
    function lev(a, b,   la, lb, i, j, d, x, y) {
      a = tolower(a); b = tolower(b); la = length(a); lb = length(b)
      for (j = 0; j <= lb; j++) d[0, j] = j
      for (i = 1; i <= la; i++) {
        d[i, 0] = i
        for (j = 1; j <= lb; j++) {
          x = d[i - 1, j - 1] + (substr(a, i, 1) != substr(b, j, 1))
          y = d[i - 1, j] + 1; if (y < x) x = y
          y = d[i, j - 1] + 1; if (y < x) x = y
          d[i, j] = x
        }
      }
      return d[la, lb]
    }
    NF { s = lev(w, $0); if (best == "" || s < bs) { best = $0; bs = s } }
    END { if (best != "") print best }'
}

# nearest WORD: "; did you mean X?" for X the line on stdin closest to WORD, nothing without lines
nearest() { local c; c=$(closest "$1"); [ -z "$c" ] || printf '; did you mean %s?' "$c"; }

# known KIND VALUE: whether VALUE is the id of a record the last `list KIND` printed; on the first miss the list runs
# again, and a list that prints nothing knows every value
declare -A REFRESHED=()
known() {
  local ids
  ids=$(cached "$1")
  grep -qxF -- "$2" <<<"$ids" && return 0
  if [ -z "${REFRESHED[$1]-}" ]; then
    REFRESHED[$1]=1
    "$SLURMCTL_SELF" list "$1" </dev/null >/dev/null 2>&1 || true
    ids=$(cached "$1")
  fi
  [ -z "$ids" ] || grep -qxF -- "$2" <<<"$ids"
}

# check_states WHAT STATES: exit 2 unless each comma-separated name is a state group of the jobs settings or one of
# their states, case aside, naming the closest
check_states() {
  local s k vocab rest=$2,
  vocab=$(for k in "${!CONF[@]}"; do
      [[ $k != jobs.* || ! ${CONF[$k]} =~ ^[A-Z_,]+$ ]] || { echo "${k#jobs.}"; tr ',' '\n' <<<"${CONF[$k]}"; }
    done | sort -u)
  while [ -n "$rest" ]; do
    s=${rest%%,*} rest=${rest#*,}
    [ -n "$s" ] || continue
    S=$s awk 'BEGIN { s = tolower(ENVIRON["S"]) } tolower($0) == s { f = 1; exit } END { exit !f }' <<<"$vocab" ||
      usage_error "$1: no state $s$(nearest "$s" <<<"$vocab")"
  done
}

# missing_ids WHAT ROWS: status 1 after an error for each id of ARGS that no row of ROWS is, or is a task or the job of
# it, naming the closest id
missing_ids() {
  local a rc=0
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    awk -F'\t' -v a="$a" -v j="${a%%_*}" '$1 "" == a "" || $1 "" == j "" || index($1, a "_") == 1 { f = 1; exit } END { exit !f }' <<<"$2" ||
      { say "$1: no job $a$({ cut -f1 <<<"$2"; cached jobs; } | sort -u | nearest "$a")"; rc=1; }
  done
  return $rc
}

# check_known WHAT KIND VALUE: exit 2 unless VALUE is a record of list KIND, naming the closest one
check_known() { known "$2" "$3" || usage_error "$1: no $3 in list $2$(cached "$2" | nearest "$3")"; }

# hosts LIST: the names of a Slurm host list such as a[1-3,05],b, one per line
hosts() {
  LIST=$1 awk 'BEGIN {
    s = ENVIRON["LIST"]
    while (s != "") {
      if (match(s, /^[^,[]*\[[^]]*\][^,]*/)) { item = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 2) }
      else { item = s; sub(/,.*/, "", item); s = index(s, ",") ? substr(s, index(s, ",") + 1) : "" }
      if (item == "") continue
      if (!match(item, /\[[^]]*\]/)) { print item; continue }
      pre = substr(item, 1, RSTART - 1); post = substr(item, RSTART + RLENGTH); n = split(substr(item, RSTART + 1, RLENGTH - 2), r, ",")
      for (i = 1; i <= n; i++)
        if (split(r[i], b, "-") == 2) for (x = b[1] + 0; x <= b[2] + 0; x++) print pre sprintf("%0" length(b[1]) "d", x) post
        else print pre r[i] post
    }
  }'
}

# check_values WHAT KIND VALUES: check_known for each value of a comma-separated list, or of a host list for nodes;
# empty and null values, and a node list that names a file, pass
check_values() {
  local v
  case $3 in "" | "(null)" | None | */*) return 0 ;; esac
  if [ "$2" = nodes ]; then hosts "$3"; else tr ',' '\n' <<<"$3"; fi |
    while IFS= read -r v; do check_known "$1" "$2" "$v"; done || exit 2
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

# AWK_ESC: the awk function esc(S), S as a record field the way tierctl writes one: \\ \t \n \r, and \xNN for each
# other control byte and each byte that is no part of a UTF-8 character; awk runs it with LC_ALL=C
AWK_ESC='
function esc(s,    out, i, n, c, b, m) {
    if (!esc_ord[" "]) for (i = 1; i < 256; i++) esc_ord[sprintf("%c", i)] = i
    n = length(s); out = ""
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1); b = esc_ord[c]
        if (c == "\\") out = out "\\\\"
        else if (c == "\t") out = out "\\t"
        else if (c == "\n") out = out "\\n"
        else if (c == "\r") out = out "\\r"
        else if (b < 32 || b == 127) out = out sprintf("\\x%02x", b)
        else if (b < 128) out = out c
        else if ((m = esc_utf8(s, i, n))) { out = out substr(s, i, m); i += m - 1 }
        else out = out sprintf("\\x%02x", b)
    }
    return out
}
function esc_utf8(s, i, n,    b, m, lo, hi, k, c) {
    b = esc_ord[substr(s, i, 1)]
    if (b >= 194 && b <= 223) m = 2; else if (b >= 224 && b <= 239) m = 3; else if (b >= 240 && b <= 244) m = 4; else return 0
    if (i + m - 1 > n) return 0
    lo = b == 224 ? 160 : b == 240 ? 144 : 128; hi = b == 237 ? 159 : b == 244 ? 143 : 191
    c = esc_ord[substr(s, i + 1, 1)]; if (c < lo || c > hi) return 0
    for (k = 2; k < m; k++) { c = esc_ord[substr(s, i + k, 1)]; if (c < 128 || c > 191) return 0 }
    return m
}'

# tsv_plain VALUE: whether the value is a record field as it is: no backslash, control byte or byte past ASCII
tsv_plain() { local LC_ALL=C; [[ $1 != *[[:cntrl:]\\$'\x80'-$'\xff']* ]]; }

# tsv_esc VALUE: the value as a record field, escaped by AWK_ESC
tsv_esc() {
  if tsv_plain "$1"; then printf '%s' "$1"; return; fi
  TEXT=$1 LC_ALL=C awk "$AWK_ESC"'BEGIN { printf "%s", esc(ENVIRON["TEXT"]) }'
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
    tsv_plain "$f" || f=$(tsv_esc "$f")
    out+=$sep$f sep=$'\t'
  done
  printf '%s\n' "$out"
}

# shq WORD...: the words quoted for sh and joined by spaces; unshq reads them back
shq() {
  local w out= sep=
  for w; do
    if [[ $w =~ ^[A-Za-z0-9_./=:,@%+-]+$ ]]; then out+=$sep$w; else out+="$sep'${w//\'/\'\\\'\'}'"; fi
    sep=' '
  done
  printf '%s\n' "$out"
}

# unshq LINE: the words of a line shq wrote, into SHQ_WORDS, read without running or expanding anything; fails on any
# other text
unshq() {
  local s=$1 w n plain='^[A-Za-z0-9_./=:,@%+-]+' quoted="^'[^']*'" quote="^\\\\'"
  SHQ_WORDS=()
  while [ -n "$s" ]; do
    w= n=0
    while [ -n "$s" ] && [ "${s:0:1}" != ' ' ]; do
      if [[ $s =~ $plain ]]; then w+=${BASH_REMATCH[0]}
      elif [[ $s =~ $quoted ]]; then w+=${BASH_REMATCH[0]:1:${#BASH_REMATCH[0]}-2}
      elif [[ $s =~ $quote ]]; then w+="'"
      else return 1; fi
      s=${s:${#BASH_REMATCH[0]}} n=$((n + 1))
    done
    [ "$n" -gt 0 ] || return 1
    SHQ_WORDS+=("$w") s=${s#' '}
  done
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

# state_words STATES: the Slurm states of comma-separated state names and groups of the jobs settings, comma-separated
state_words() {
  local s out= group rest=$1,
  while [ -n "$rest" ]; do
    s=${rest%%,*} rest=${rest#*,}
    [ -n "$s" ] || continue
    group=$(conf "jobs.${s,,}")
    if [[ $group =~ ^[A-Z_,]+$ ]]; then s=$group; else s=${s^^}; fi
    out+=${out:+,}$s
  done
  printf '%s' "$out"
}

# state_regex STATES: an anchored regex for the state_words of STATES
state_regex() { local w; w=$(state_words "$1"); printf '^(%s)' "${w//,/|}"; }

# hold LOCK WHAT [-s]: the lock file LOCK on a new descriptor HELD, open for reading and writing as NFS needs for a
# shared and an exclusive lock, shared with -s; a run that must wait for another says first that it waits for WHAT,
# and a lock flock cannot take ends the run
hold() {
  local mode=${3:--x} rc=0
  exec {HELD}<>"$1"
  flock -n "$mode" "$HELD" || rc=$?
  [ $rc != 1 ] || { say "waiting for $2"; rc=0; flock "$mode" "$HELD" || rc=$?; }
  [ $rc = 0 ] || die "cannot lock $1"
}

# AWK_COMMENT: awk functions on a job's comment, KEY=VALUE or TEXT items joined by commas, a blank, control byte, comma
# or % that starts no %XX written %XX: pdec(S) undoes %XX; cget(C, KEY), the first KEY of C; job_comment(C, LINE), C,
# else the --comment of the submit line; mine(C, DIR, ROOT), whether C names the project ROOT or DIR is ROOT or in it
AWK_COMMENT='
function pdec(s,    out, i, h) {
    while ((i = index(s, "%")) > 0) {
        h = tolower(substr(s, i + 1, 2))
        if (h !~ /^[0-9a-f][0-9a-f]$/) { out = out substr(s, 1, i); s = substr(s, i + 1); continue }
        out = out substr(s, 1, i - 1) sprintf("%c", (index("0123456789abcdef", substr(h, 1, 1)) - 1) * 16 + index("0123456789abcdef", substr(h, 2, 1)) - 1); s = substr(s, i + 3)
    }
    return out s
}
function cget(c, key,    n, i, it) {
    n = split(c, it, ",")
    for (i = 1; i <= n; i++) if (index(it[i], key "=") == 1) return pdec(substr(it[i], length(key) + 2))
    return ""
}
function job_comment(c, line,    i) {
    if (c != "" && c != "(null)") return c
    line = " " line
    if ((i = index(line, " --comment=")) > 0) line = substr(line, i + 11)
    else if ((i = index(line, " --comment ")) > 0) { line = substr(line, i + 11); sub(/^ +/, "", line) }
    else return ""
    sub(/[ \t\n\037].*/, "", line)
    return line
}
function mine(c, dir, root,    p) {
    p = cget(c, "project")
    return (p != "" && p "" == root "") || dir "" == root "" || index(dir, root "/") == 1
}'

# submit_comment GIVEN ROOT: the comment of a job of the project ROOT: its commit, branch, remote and project, each
# unless an item of GIVEN, the comment the user gave, names it, then the items of GIVEN
submit_comment() {
  local commit branch remote
  commit=$(git -C "$2" rev-parse HEAD 2>/dev/null) || commit=
  branch=$(git -C "$2" branch --show-current 2>/dev/null) || branch=
  remote=$(git -C "$2" remote get-url origin 2>/dev/null) || remote=
  GIVEN=$1 COMMIT=$commit BRANCH=$branch REMOTE=$remote PROJECT=$2 LC_ALL=C awk '
    function enc(s,    out, i, c) {
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        out = out (ord[c] <= 32 || ord[c] == 127 || c == "," || (c == "%" && substr(s, i + 1, 2) !~ /^[0-9A-Fa-f][0-9A-Fa-f]$/) ? sprintf("%%%02X", ord[c]) : c)
      }
      return out
    }
    BEGIN {
      for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i
      n = split(ENVIRON["GIVEN"], it, ",")
      for (i = 1; i <= n; i++)
        if (match(it[i], /^[A-Za-z_][A-Za-z0-9_.-]*=/)) { k = substr(it[i], 1, RLENGTH - 1); given[k] = 1; rest[++m] = k "=" enc(substr(it[i], RLENGTH + 1)) }
        else if (it[i] != "") rest[++m] = enc(it[i])
      n = split("commit branch remote project", keys, " ")
      for (i = 1; i <= n; i++) if (!(keys[i] in given) && ENVIRON[toupper(keys[i])] != "") out = out (out == "" ? "" : ",") keys[i] "=" enc(ENVIRON[toupper(keys[i])])
      for (i = 1; i <= m; i++) out = out (out == "" ? "" : ",") rest[i]
      printf "%s", out
    }'
}

# sacct_join: the records sacct -P prints on stdin, a newline in the last field, the submit line, joined as a byte \037
sacct_join() {
  awk 'NR > 1 && $0 !~ /^[0-9]+([_+.][^\t ]*)?\t/ { r = r "\037" $0; next } { if (NR > 1) print r; r = $0 } END { if (NR) print r }'
}

# spec_options COMMAND: SPELLING TAB NAME TAB TAKES_VALUE for each option the command's synopsis lists
spec_options() {
  CMD=$1 awk -F'\t' '
    BEGIN { cmd = ENVIRON["CMD"] }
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
      --*=*)
        sp=${1%%=*}
        [ "${values[$sp]-}" = 1 ] || usage_error "$cmd: unknown option $sp$(printf '%s\n' "${!names[@]}" | nearest "$sp")"
        OPT[${names[$sp]}]=${1#*=} ;;
      -?*)
        [ -n "${names[$1]-}" ] || usage_error "$cmd: unknown option $1$(printf '%s\n' "${!names[@]}" | nearest "$1")"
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

# rst_page FILE: FILE with the text between each `.. @generated NAME` and its `.. @end NAME` line made from the spec and
# the defaults, NAME being commands, options or settings
rst_page() {
  local cmds opts settings
  # shellcheck disable=SC2016
  local awk_lib='
    function esc(s) { gsub(/\*/, "\\*", s); gsub(/`/, "\\`", s); gsub(/\|/, "\\|", s); return s }
    function fold(s, pad,   n, w, i, line, out) {
      n = split(s, w, " "); out = ""; line = pad
      for (i = 1; i <= n; i++) {
        if (line != pad && length(line) + 1 + length(w[i]) > 118) { out = out line "\n"; line = pad }
        line = line (line == pad ? "" : " ") w[i]
      }
      return out line
    }
    # a word of a synopsis: options in bold, METAVARS in italics with the dots that follow them, the brackets around as they are
    function word(w,   pre, post, core, dots) {
      pre = ""; post = ""
      while (w ~ /^[[(]/) { pre = pre substr(w, 1, 1); w = substr(w, 2) }
      while (w ~ /[])., ]$/) { post = substr(w, length(w), 1) post; w = substr(w, 1, length(w) - 1) }
      core = w; dots = ""
      if (match(post, /^\.+/)) dots = substr(post, 1, RLENGTH)
      if (core ~ /^--?[A-Za-z][-A-Za-z]*$/) core = "**" core "**"
      else if (core ~ /^[A-Z][A-Z]+$/) { core = "*" core dots "*"; post = substr(post, length(dots) + 1) }
      else if (core ~ /^[A-Z][A-Z]+=[A-Z][A-Z]+$/) { split(core, kv, "="); core = "*" kv[1] "*\\ =\\ *" kv[2] dots "*"; post = substr(post, length(dots) + 1) }
      else core = esc(core)
      return pre core post
    }
    function words(s,   n, w, i, out) {
      n = split(s, w, " "); out = ""
      for (i = 1; i <= n; i++) out = out (i > 1 ? " " : "") word(w[i])
      return out
    }'
  cmds=$(awk -F'\t' "$awk_lib"'
    $1 == "group" { print $2; s = ""; for (i = 0; i < length($2); i++) s = s "-"; print s; print "" }
    $1 == "cmd" { printf "**slurmctl %s**%s\n   %s\n\n", $2, ($3 == "" ? "" : " " words($3)), esc($4) }' "$SPEC")
  opts=$(awk -F'\t' "$awk_lib"'
    $1 == "opt" { m = split($2, sp, " "); s = ""
      for (i = 1; i <= m; i++) s = s (i > 1 ? ", " : "") "**" sp[i] "**"
      if ($3 != "") s = s " *" $3 "*"
      printf "%s\n   %s\n\n", s, esc($4) }' "$SPEC")
  settings=$(awk "$awk_lib"'
    NR <= 3 { next }
    /^\[/ { sec = $0; gsub(/[][]/, "", sec); next }
    /^#/ { sub(/^# ?/, ""); text = text (text == "" ? "" : " ") $0; next }
    /=/ { k = $0; sub(/[ \t]*=.*/, "", k); v = $0; sub(/^[^=]*=[ \t]*/, "", v)
          printf "**%s.%s**\n%s\n\n", sec, k, fold((text == "" ? "" : esc(text) " ") "Default: ``" v "``.", "   "); text = "" }
    /^$/ { text = "" }' "$DEFAULTS")
  CMDS=$cmds OPTS=$opts SETTINGS=$settings awk '
    /^\.\. @generated (commands|options|settings)$/ {
      print; print ""
      body = ENVIRON[$3 == "commands" ? "CMDS" : $3 == "options" ? "OPTS" : "SETTINGS"]
      if (body != "") print body
      print ""; skip = 1; next
    }
    skip && /^\.\. @end / { skip = 0 }
    !skip { print }' "$1"
}

# output HEADER...: records on stdin to stdout, on a terminal aligned under a header and states colored; a list
# command also keeps its records in the cache folder as KIND.tsv, which completion reads
output() {
  local tmp rc=0
  if [ -n "$CACHED" ] && mkdir -p "$CACHE_DIR" 2>/dev/null && tmp=$(mktemp "$CACHE_DIR/.$CACHED.XXXXXX" 2>/dev/null); then
    tee "$tmp" | show "$@" || rc=$?
    mv -f "$tmp" "$CACHE_DIR/$CACHED.tsv" 2>/dev/null || rm -f "$tmp"
    return $rc
  fi
  show "$@"
}

show() {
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
    case ${w[i]} in -C) i=$((i + 2)) ;; -*) i=$((i + 1)) ;; *) break ;; esac
  done
  if [ $i -ge $n ]; then
    case $cur in
      -*) printf '%s\n' -h --help -V --version -n --dry-run -C ;;
      *) awk -F'\t' '$1 == "cmd" { split($2, c, " "); print c[1] }' "$SPEC" | sort -u ;;
    esac | complete_filter "$cur"
    return 0
  fi
  verb=${w[i]} i=$((i + 1))
  if VERB=$verb awk -F'\t' '$1 == "cmd" && index($2, ENVIRON["VERB"] " ") == 1 { f = 1 } END { exit !f }' "$SPEC"; then
    if [ $i -ge $n ]; then
      VERB=$verb awk -F'\t' '$1 == "cmd" && index($2, ENVIRON["VERB"] " ") == 1 { split($2, c, " "); print c[2] }' "$SPEC" |
        complete_filter "$cur"
      return 0
    fi
    key="$verb ${w[i]}" i=$((i + 1))
  else
    key=$verb
  fi
  if [ "$key" = submit ]; then
    # the options of the batch command and the values of submit.values; after -- or a script, files
    batch_options cached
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
      cached "$meta" | prefixed "$prev" | complete_filter "$cur"
      return 0
    fi
    { for prev in "${!BATCH_TAKES[@]}"; do
        case $prev in --*) if [ "${BATCH_TAKES[$prev]}" = 1 ]; then echo "$prev="; else echo "$prev"; fi ;; esac
      done; echo --dry-run; } | sort | complete_filter "$cur"
    return 0
  fi
  if [ $n -gt $i ]; then
    prev=${w[n - 1]}
    takes=$(spec_options "$key" | PREV=$prev awk -F'\t' '$1 "" == ENVIRON["PREV"] "" { print $3 }')
    if [ "$takes" = 1 ]; then
      meta=$(PREV=$prev awk -F'\t' '$1 == "opt" && index(" " $2 " ", " " ENVIRON["PREV"] " ") { print $3 }' "$SPEC")
      complete_values "$meta" "$cur"
      return
    fi
  fi
  case $cur in -*) spec_options "$key" | cut -f1 | complete_filter "$cur"; return 0 ;; esac
  case $key in
    "list nodes") complete_values NODE "$cur" ;;
    "list allocation") complete_values ACCOUNT "$cur" ;;
    "list logs" | "pack logs") complete_values LOG "$cur" ;;
    cat) { complete_values ID "$cur"; complete_values LOG "$cur"; } ;;
    update)
      if [[ $cur == *=* || " ${w[*]:i:n-i} " == *=* ]]; then complete_keys "$cur"; else { complete_values ID "$cur"; complete_keys "$cur"; }; fi ;;
    "list jobs" | "list tasks" | "list settings" | "list usage" | cancel | resubmit) complete_values ID "$cur" ;;
  esac
}

complete_filter() { PREFIX=$1 awk 'index($0, ENVIRON["PREFIX"]) == 1'; }

# prefixed TEXT: each line of stdin after TEXT
prefixed() { PREFIX=$1 awk '{ print ENVIRON["PREFIX"] $0 }'; }

# cached KIND [FIELD]: a field, the first by default, of the records the last `list KIND` printed
cached() { cut -f"${2:-1}" "$CACHE_DIR/$1.tsv" 2>/dev/null || true; }

# complete_values METAVAR WORD: the values of a metavar that start with WORD, from the configuration and the cache
# of the list commands; 3 for file names
complete_values() {
  case $1 in
    DIR | PATH) return 3 ;;
    STATE) { conf_list jobs.ended; conf_list jobs.active; printf '%s\n' active ended failed; } | sort -u ;;
    PERIOD) printf '%s\n' month week ;;
    NODESTATE) cached nodes 3 | sed 's/[^a-z]*$//' | sort -u ;;
    PART) cached partitions ;;
    ACCOUNT) cached accounts ;;
    NODE) cached nodes ;;
    LOG) cached logs ;;
    ID) cached jobs ;;
  esac | complete_filter "$2"
}

# complete_keys WORD: KEY= for each key update changes, or KEY=VALUE once the key is typed
complete_keys() {
  local k=${1%%=*} source
  if [[ $1 != *=* ]]; then
    conf_list update.keys | sed 's/$/=/' | complete_filter "$1"
    return 0
  fi
  source=$(conf "update.values.$k")
  [ -n "$source" ] || return 0
  cached "$source" | prefixed "$k=" | complete_filter "$1"
}

cmd_list_config() {
  parse_args "list config" "$@"
  local k
  {
    for k in "${!CONF[@]}"; do record "$k" "${CONF[$k]}" "${ORIGIN[$k]}"; done
    record dirs.config "$CONFIG_DIR" "${SLURMCTL_CONFIG_DIR:+SLURMCTL_CONFIG_DIR}"
    record dirs.data "$DATA_DIR" "${SLURMCTL_DATA_DIR:+SLURMCTL_DATA_DIR}"
    record dirs.state "$STATE_DIR" "${SLURMCTL_STATE_DIR:+SLURMCTL_STATE_DIR}"
    record dirs.cache "$CACHE_DIR" "$CACHE_ORIGIN"
  } | sort | output KEY VALUE ORIGIN
}

# Old command names and the commands that replaced them, for the error a caller of an old name gets.
REPLACED="history:list jobs|status:list jobs ID, list usage ID|util:list usage ID|nodes:list nodes|info:list nodes|jobs:list jobs|usage:list allocation|tail:cat ID|head:cat ID|less:cat ID|watch:cat -f ID|errors:cat ID.err|pop:list jobs|health:list config|throttle:update ID ArrayTaskThrottle=N"

# command_key VERB [KIND]: the spec's name of the command, VERB KIND or VERB; nothing when there is none
command_key() {
  VERB=$1 KIND=${2-} awk -F'\t' '
    BEGIN { v = ENVIRON["VERB"]; k = ENVIRON["KIND"] }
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
      -*) usage_error "unknown option $1$(printf '%s\n' -h --help -V --version -n --dry-run -C | nearest "$1")" ;;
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
  esac
  key=$(command_key "$verb" "${1-}")
  if [ -z "$key" ]; then
    a=$(VERB=$verb awk -F'\t' '$1 == "cmd" && index($2, ENVIRON["VERB"] " ") == 1 { split($2, c, " "); printf "%s%s", s, c[2]; s = ", " }' "$SPEC")
    if [ -n "$a" ]; then
      case ${1-} in "" | -*) usage_error "$verb: give a kind: $a" ;; esac
      usage_error "$verb: no kind $1$(tr -d ' ' <<<"$a" | tr ',' '\n' | nearest "$1")"
    fi
    a=$(tr '|' '\n' <<<"$REPLACED" | VERB=$verb awk -F: '$1 == ENVIRON["VERB"] { print $2 }')
    [ -z "$a" ] || usage_error "$verb: no such command; use: slurmctl $a"
    usage_error "$verb: no such command$(awk -F'\t' '$1 == "cmd" { split($2, c, " "); print c[1] }' "$SPEC" | sort -u | nearest "$verb")"
  fi
  [ "$key" = "$verb" ] || shift
  case $key in "list "*) CACHED=${key#list } ;; esac
  "cmd_${key// /_}" "$@"
}
