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
SEP=@@                 # between the fields that squeue and sacct print: any shell takes it without quotes
ECHO= DIM= PLAIN= NOTE= LIMIT=  # the descriptor for the command lines of the programs run, empty for none, their style, a comment
CALLED=()
HEADED=                # set once the header of the table is printed

say() { printf 'slurmctl: %s\n' "$*" >&2; }
die() { say "$*"; exit 1; }
usage_error() { say "$*"; exit 2; }

# called: CALLED, NAME=VALUE of each variable that the caller exported and that a program started now would not get so,
# since slurmctl has a variable of that name
called() {
  local v
  local -A given=()
  CALLED=()
  while IFS= read -r -d '' v; do given[$v]=1; done < <(env -0)
  while IFS= read -r -d '' v; do
    case $v in PWD=* | OLDPWD=* | SHLVL=* | _=*) continue ;; esac
    if [[ $v == ?*=* && -z ${given[$v]+x} ]]; then CALLED+=("$v"); fi
  done <"/proc/$$/environ"
}

# wrap PROGRAM ARG...: run PROGRAM after its command line, with the variables of CALLED, for LIMIT seconds when it is set;
# PROGRAM does not get ECHO
wrap() {
  echo_line "$NOTE" "$@"
  set -- ${CALLED[@]+env "${CALLED[@]}"} "$@"
  if [ -n "$ECHO" ]; then ${LIMIT:+timeout "$LIMIT"} "$@" {ECHO}>&-; else ${LIMIT:+timeout "$LIMIT"} "$@"; fi
}

# echo_line NOTE PROGRAM ARG...: the command line of one of echo_programs on ECHO, as a shell takes it, NOTE its comment
echo_line() {
  local w line=
  [ -n "$ECHO" ] && [[ " ${CONF[echo_programs]//,/ } " == *" $2 "* ]] || return 0
  for w in "${@:2}"; do
    if [[ $w == *[[:cntrl:]]* ]]; then printf -v w %q "$w"; else w=$(shq "$w"); fi
    line+=${line:+ }$w
  done
  printf '%s\n' "$DIM$line${1:+ # $1}$PLAIN" >&"$ECHO"
}

# colored FD: whether the descriptor FD is coloured; auto asks for a terminal, no NO_COLOR and a TERM but dumb
colored() {
  case ${CONF[color]} in
    always) ;;
    never | "") return 1 ;;
    *) [ -t "$1" ] && [ -z "${NO_COLOR-}" ] && [ "${TERM-dumb}" != dumb ] ;;
  esac
}

# open_echo: ECHO, DIM and PLAIN as the settings echo, color and colors say
open_echo() {
  [ "${CONF[echo]}" = always ] || { [ "${CONF[echo]}" = auto ] && [ -t 2 ]; } || return 0
  exec {ECHO}>&2
  if colored 2 && [[ :${CONF[colors]}: =~ :command=([0-9;]+): ]]; then DIM=$'\e['${BASH_REMATCH[1]}m PLAIN=$'\e[0m'; fi
}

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

# check_setting KEY: exit 2 unless a setting of the user is one of the defaults, a number where the default is one, a
# value that echo, color, echo_programs or colors takes, or a key of submit.values (an option of the batch command, once
# submit has cached them) or of update.values (a key of update.keys) whose value is a list kind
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
    echo | color)
      [ -z "$v" ] || printf '%s\n' always auto never | grep -xF -- "$v" >/dev/null ||
        usage_error "$at: not always, auto or never: $v$(printf '%s\n' always auto never | nearest "$v")" ;;
    echo_programs)
      for opt in ${v//,/ }; do
        [[ " ${DEF[$k]} " == *" $opt "* ]] || usage_error "$at: slurmctl runs no $opt$(tr ' ' '\n' <<<"${DEF[$k]}" | nearest "$opt")"
      done ;;
    colors)
      [[ $v =~ ^(command=[0-9]+(;[0-9]+)*)?$ ]] || usage_error "$at: not command=SGR, such as ${DEF[$k]}: $v" ;;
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
    (CACHED=$1; "cmd_list_$1") </dev/null >/dev/null 2>&1 || true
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

# fields KIND N: the records of squeue or sacct on stdin, N fields with SEP between them, as KIND and the fields apart by
# tabs; a line that starts no record is the rest of the one before, whose last field held a newline, here a byte \037
fields() {
  awk -v kind="$1" -v n="$2" -v sep="$SEP" '
    function put(s,    i, k, out) {
      for (i = 1; i < n && (k = index(s, sep)) > 0; i++) { out = out "\t" substr(s, 1, k - 1); s = substr(s, k + length(sep)) }
      print kind out "\t" s
    }
    NR > 1 && substr($0, 1, index($0, sep) - 1) !~ /^[0-9]+([_+.][^ ]*)?$/ { r = r "\037" $0; next }
    { if (NR > 1) put(r); r = $0 }
    END { if (NR) put(r) }'
}

# queue KIND FORMAT: the user's jobs in the queue, those of hidden partitions too (-a), each task by itself, with the fields
# of FORMAT, words such as %T
queue() { wrap squeue -a -u "$USER" -h -r -o "${2// /$SEP}" </dev/null | fields "$1" "$(wc -w <<<"$2")"; }

# accounting KIND FIELDS OPTION...: the records of sacct, with the fields of FIELDS, joined by commas
accounting() { wrap sacct -n -P "--delimiter=$SEP" "${@:3}" -o "$2" </dev/null | fields "$1" "$(tr ',' '\n' <<<"$2" | wc -l)"; }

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

# help [VERB [KIND]]: the help of the tool, or of the commands of VERB, or of the command VERB KIND
help() {
  awk -F'\t' -v verb="${1-}" -v kind="${2-}" '
    # entry TERM TEXT: TERM, then TEXT from column 31 on, folded at 80 columns
    function entry(l, d,    n, w, i, line) {
      if (length(l) > 30) { print l; l = "" }
      n = split(d, w, " "); line = sprintf("%-31s", l) w[1]
      for (i = 2; i <= n; i++)
        if (length(line) + 1 + length(w[i]) > 80) { print line; line = sprintf("%31s", "") w[i] } else line = line " " w[i]
      print line
    }
    function bare(s) { gsub(/\[(-[^]]*|OPTION\.\.\.)\] ?/, "", s); sub(/ $/, "", s); return s }
    function option(sp, meta, d,    n, p, i, l) {
      n = split(sp, p, " ")
      for (i = 1; i <= n; i++) l = l (i > 1 ? ", " : "") p[i]
      entry("  " l (meta == "" ? "" : " " meta), d)
    }
    $1 == "about" { about = $2 }
    $1 == "verb" { verbs[$2] = $3 }
    $1 == "group" { title[++groups] = $2 }
    $1 == "cmd" { name[++cmds] = $2; syn[cmds] = $3; text[cmds] = $4; group[cmds] = groups }
    $1 == "opt" { spell[++opts] = $2; meta[opts] = $3; odesc[opts] = $4; n = split($2, p, " "); for (i = 1; i <= n; i++) at[p[i]] = opts }
    $1 == "arg" { acmd[++args] = $2; aname[args] = $3; adesc[args] = $4 }
    $1 == "optfor" { own[$2, $3] = $4; added[$2] = added[$2] " [" $3 "]" }
    END {
      if (kind != "") for (c = 1; c <= cmds; c++) if (name[c] == verb " " kind) one = name[c]
      for (c = 1; c <= cmds; c++)
        if (one != "" ? name[c] == one : name[c] == verb || index(name[c], verb " ") == 1) sel[++sels] = c
      if (!sels) {
        printf "slurmctl [OPTION...] COMMAND [ARG...]\n\n%s.\n", about
        for (g = 1; g <= groups; g++) {
          printf "\n%s:\n", title[g]
          for (c = 1; c <= cmds; c++) if (group[c] == g) { s = bare(syn[c]); entry("  " name[c] (s == "" ? "" : " " s), text[c]) }
        }
        printf "\nOptions:\n"
        for (i = 1; i <= 5; i++) option(spell[i], meta[i], odesc[i])
        printf "\nSee the slurmctl(1) man page for details.\n"
        exit
      }
      for (j = 1; j <= sels; j++) { c = sel[j]; print "slurmctl " name[c] (syn[c] == "" ? "" : " " syn[c]) }
      printf "\n%s.\n", one == "" && verb in verbs ? verbs[verb] : text[sel[1]]
      for (i = 1; i <= args; i++) for (j = 1; j <= sels; j++)
        if (name[sel[j]] == acmd[i] && !(aname[i] in seen)) {
          if (!seen_args++) printf "\nArguments:\n"
          seen[aname[i]] = 1; entry("  " aname[i], adesc[i])
        }
      for (j = 1; j <= sels; j++) {
        c = name[sel[j]]; s = syn[sel[j]] added[c]
        while (match(s, /\[-[-A-Za-z]+( [A-Z]+)?\]/)) {
          split(substr(s, RSTART + 1, RLENGTH - 2), p, " "); s = substr(s, RSTART + RLENGTH)
          i = at[p[1]]; term = p[1] " " p[2]
          if ((c, p[1]) in done || term in shown) { done[c, p[1]] = 1; continue }
          done[c, p[1]] = 1
          shown[term] = 1
          if (!seen_opts++) printf "\nOptions:\n"
          option((c, p[1]) in own && p[1] == "--dry-run" ? p[1] : spell[i], p[2], (c, p[1]) in own ? own[c, p[1]] : odesc[i])
        }
      }
      printf "\nCommon options:\n"
      for (i = 2; i <= 4; i += 2) option(spell[i], meta[i], odesc[i])
      split(name[sel[1]], p, " ")
      printf "\nSee the slurmctl-%s(1) man page for details.\n", p[1]
    }' "$SPEC"
}

version() {
  if [ -f "$SLURMCTL_HOME/VERSION" ]; then cat "$SLURMCTL_HOME/VERSION"
  else git -C "$SLURMCTL_HOME" describe --always --dirty 2>/dev/null || echo unknown; fi
}

# output HEADER...: records on stdin to stdout, on a terminal aligned under a header, once with HEADED set, and states
# colored; a list command also keeps its records in the cache folder as KIND.tsv, which completion reads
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
  local head= color=
  ! colored 1 || color=1
  if [ -t 1 ]; then head=$(IFS=$'\t'; printf '%s' "$*")
  elif [ -z "$color" ]; then cat; return; fi
  awk -F'\t' -v head="$head" -v color="$color" -v headed="${HEADED-}" '
    function paint(s) {
      if (color != 1) return s
      if (s ~ /^(COMPLETED|idle)$/) return "\033[32m" s "\033[0m"
      if (s ~ /^(RUNNING|mixed|COMPLETING)/) return "\033[33m" s "\033[0m"
      if (s ~ /^(PENDING|allocated|REQUEUED)/) return "\033[34m" s "\033[0m"
      if (s ~ /^(FAILED|TIMEOUT|OUT_OF_MEMORY|NODE_FAIL|BOOT_FAIL|DEADLINE|CANCELLED|PREEMPTED|drain|down|fail)|-(low|spike)/) return "\033[31m" s "\033[0m"
      return s
    }
    BEGIN { n = split(head, h, "\t"); for (i = 1; i <= n; i++) w[i] = length(h[i]) }
    head == "" { for (i = 1; i <= NF; i++) printf "%s%s", (i > 1 ? "\t" : ""), paint($i); printf "\n"; next }
    { rows[NR] = $0; for (i = 1; i <= NF; i++) if (length($i) > w[i]) w[i] = length($i); if (NF > n) n = NF }
    END {
      if (!NR || head == "") exit
      for (i = 1; i <= n && !headed; i++) printf "%s%-*s%s", (i > 1 ? "  " : ""), (i < n ? w[i] : 0), h[i], (i < n ? "" : "\n")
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
      -*) printf '%s\n' --color=always --color=auto --color=never -h --help -V --version -n --dry-run -C ;;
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
    "list logs") complete_values LOG "$cur" ;;
    cat) { complete_values ID "$cur"; complete_values LOG "$cur"; } ;;
    update)
      if [[ $cur == *=* || " ${w[*]:i:n-i} " == *=* ]]; then complete_keys "$cur"; else { complete_values ID "$cur"; complete_keys "$cur"; }; fi ;;
    "list jobs" | "list tasks" | "list settings" | "list usage" | cancel | resubmit | watch) complete_values ID "$cur" ;;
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
REPLACED="history:list jobs|status:list jobs ID, list usage ID|util:list usage ID|nodes:list nodes|info:list nodes|jobs:list jobs|usage:list allocation|tail:cat ID|head:cat ID|less:cat ID|errors:cat ID.err|pop:list jobs|health:list config|throttle:update ID ArrayTaskThrottle=N"

# command_key VERB [KIND]: the spec's name of the command, VERB KIND or VERB; nothing when there is none
command_key() {
  VERB=$1 KIND=${2-} awk -F'\t' '
    BEGIN { v = ENVIRON["VERB"]; k = ENVIRON["KIND"] }
    $1 == "cmd" && $2 == v " " k { two = $2 }
    $1 == "cmd" && $2 == v { one = $2 }
    END { if (two != "") print two; else if (one != "") print one }' "$SPEC"
}

main() {
  local verb key a color=
  while [ $# -gt 0 ]; do
    case $1 in
      -h | --help) help; exit 0 ;;
      -V | --version) printf 'slurmctl %s\n' "$(version)"; exit 0 ;;
      --color) color=always ;;
      --color=*) color=${1#*=} ;;
      -n | --dry-run) DRY=1 ;;
      -C) [ $# -ge 2 ] || usage_error "-C needs a folder"; cd "$2" || usage_error "-C $2: no such folder"; shift ;;
      -*) usage_error "unknown option $1$(printf '%s\n' --color -h --help -V --version -n --dry-run -C | nearest "$1")" ;;
      *) break ;;
    esac
    shift
  done
  [ $# -gt 0 ] || { help >&2; exit 2; }
  verb=$1
  shift
  if [ "$verb" != submit ] && [ "$verb" != complete ]; then
    for a in "$@"; do case $a in -h | --help) help "$verb" "${1-}"; exit 0 ;; --) break ;; esac; done
  fi
  load_config
  case $verb in
    complete) [ "${1-}" != -- ] || shift; complete_words "$@"; exit ;;
  esac
  [ -z "$color" ] || { CONF[color]=$color ORIGIN[color]=--color; check_setting color; }
  open_echo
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
