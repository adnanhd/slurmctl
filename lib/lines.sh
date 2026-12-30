# lines.sh: the command lines. A step that makes, sends, changes or cancels something, and each call of a list, watch and cat, is one
# line of shell. With -v, or where the setting echo asks for it, the line stands on standard error in the form of look.sh, under a
# heading that says what it does, and bash then runs this very text. sh, bash and fish read it in the same way. What slurmctl keeps
# for itself, and what the other commands ask Slurm, has no line.

ECHO= WIDTH=0 COLOUR=0  # the descriptor for the lines, empty where they are not printed, and their look
HEADED_BY= AT=$PWD      # the last heading, and the folder in which a pasted line runs
READS=                  # set for a command that only reads
RUN= KEPT=              # the line printed last as it runs, and the file for a copy of the records of a list

# colored FD: whether the descriptor FD is coloured; auto asks for a terminal, no NO_COLOR and a TERM but dumb
colored() {
  case ${CONF[color]} in
    always) ;;
    never | "") return 1 ;;
    *) [ -t "$1" ] && [ -z "${NO_COLOR-}" ] && [ "${TERM-dumb}" != dumb ] ;;
  esac
}

# open_echo: ECHO and the look of the lines, when the setting echo asks for them
open_echo() {
  local k
  [ "${CONF[echo]}" = always ] || { [ "${CONF[echo]}" = auto ] && [ -t 2 ]; } || return 0
  exec {ECHO}>&2
  [ ! -t 2 ] || read -r _ WIDTH < <(stty size <&2 2>/dev/null) || WIDTH=0
  ! colored 2 || COLOUR=1
  for k in "${!LOOK[@]}"; do LOOK[$k]=${CONF[echo_colors.$k]-}; done
}

# shut_echo: no more lines
shut_echo() { [ -z "$ECHO" ] || exec {ECHO}>&-; ECHO=; }

# heading TEXT [remove]: TEXT above the lines to come, once for those that share it
heading() {
  [ -n "$ECHO" ] && [ "$1" != "$HEADED_BY" ] || return 0
  HEADED_BY=$1
  look "# ${1//[[:cntrl:]]/ }" "$WIDTH" "$COLOUR" "${2:-heading}"
  printf '%s\n' "$SHOWN" >&"$ECHO"
}

# quoted WORD...: the words as a shell takes them; a quote stands outside the quotes, and so does a backslash that fish would
# read with the character after it
quoted() {
  local w out= t back="'\\\\'" quote="'\\''"
  for w; do
    if [[ $w == *[[:cntrl:]]* ]]; then
      t=${w##*[!$'\n']}  # the newlines at its end, which $( ) would take away
      w="\"\$($(writes "${w%"$t"}"))$t\""
    elif [[ ! $w =~ ^[A-Za-z0-9_./=:,@%+-]+$ ]]; then
      w=${w//\\\\/$'\1\1'} w=${w//\\\'/$'\1\2'} w=${w//\'/$'\2'}
      [[ $w != *\\ ]] || w=${w%\\}$'\1'
      w=${w//$'\1'/"$back"} w=${w//$'\2'/"$quote"} w="'$w'"
    fi
    out+=${out:+ }$w
  done
  printf '%s\n' "$out"
}

# writes TEXT: the printf that writes TEXT
writes() {
  local LC_ALL=C t=${1//\\/\\\\} c o
  t=${t//%/%%} t=${t//$'\t'/\\t} t=${t//$'\r'/\\r} t=${t//$'\n'/\\n}
  while [[ $t =~ [[:cntrl:]]|^- ]]; do
    c=${BASH_REMATCH[0]}
    printf -v o '\\%03o' "'$c"
    if [ "$c" = - ]; then t=$o${t#-}; else t=${t//"$c"/"$o"}; fi
  done
  printf 'printf %s\n' "$(quoted "$t")"
}

# the variables and options whose value is a password
SECRETS='[A-Z0-9_]*(PASSWORD|PASSWD|PASSPHRASE|PASSCOMMAND|SECRET|API_?KEY|ACCESS_?KEY)[A-Z0-9_]*|([A-Z0-9_]*_)?(PASS|TOKEN)(_[A-Z0-9_]*)?|--?(password|passphrase|token|secret|api[-_]?key)'

# masked LINE: LINE with *** for the login in a URL and for the value of each of SECRETS, up to a blank outside of its quotes
masked() {
  local q="'\\\\''"  # a quote in a quoted word
  LC_ALL=C sed -E "s#([a-z][a-z0-9+.-]*://)[^/@ '\"]+@#\1***@#g; s#'($SECRETS)=([^']|$q)*'#'\1=***'#g
    s#(^|[^A-Za-z0-9_-])($SECRETS)=($q[^']*$q|\"[^\"']*\"|[^ '\"])+#\1\2=***#g" <<<"$1"
}

# print_line LINE: LINE on ECHO, and RUN, LINE as it stands there; a password of LINE is printed as ***
print_line() {
  local shown=$1
  RUN=$1
  [ -n "$ECHO" ] || return 0
  [[ ! $shown =~ $SECRETS && $shown != *://*@* ]] || shown=$(masked "$shown")
  look "$shown" "$WIDTH" "$COLOUR"
  printf '%s\n' "$SHOWN" >&"$ECHO"
  [ "$shown" != "$1" ] || RUN=$LOOKED
}

# called: CALLED, NAME=VALUE of each variable that the caller exported and that a program started now would not get so, since slurmctl
# has a variable of that name
called() {
  local v
  local -A given=()
  CALLED=()
  while IFS= read -r -d '' v; do given[$v]=1; done < <(env -0)
  while IFS= read -r -d '' v; do
    case $v in PWD=* | OLDPWD=* | SHLVL=* | SLURMCTL_KEEP=* | _=*) continue ;; esac
    if [[ $v == ?*=* && -z ${given[$v]+x} ]]; then CALLED+=("$v"); fi
  done <"/proc/$$/environ"
}

# run_line LINE: bash runs LINE with the variables of the shell that called slurmctl, which BASH_ENV does not change with -p, and
# without the descriptors of slurmctl; one that is too long for a word of a command reaches bash as a file, whose descriptor its
# first command closes
run_line() {
  local -a CALLED=()
  called
  set -- "$1" ${CALLED[@]+env "${CALLED[@]}"} bash -p -o pipefail
  if [ "${#1}" -le 30000 ]; then closed "${@:2}" -c "$1"; else closed "${@:2}" /dev/fd/3 3<<<"exec 3<&-; $1"; fi
}
closed() { if [ -n "$ECHO" ]; then "$@" {ECHO}>&-; else "$@"; fi; }

# step LINE: LINE is printed and run; with -n it is printed alone
step() {
  print_line "$1"
  [ "$DRY" = 1 ] || run_line "$RUN"
}

# folder: cd to the present folder as a line of its own, when a line pasted before it would run in another
folder() { [ "$AT" = "$PWD" ] || { print_line "cd $(quoted "$PWD")"; AT=$PWD; }; }

# asked LINE: a call that only reads, run with its output as that of asked, and printed by a command of READS
asked() {
  RUN=$1
  [ -z "$READS" ] || print_line "$1"
  run_line "$RUN"
}

# wrap PROGRAM ARG...: asked for one program
wrap() { asked "$(quoted "$@")"; }

# lib NAME: the file NAME of lib/ as a word of a line, the home folder as ~
lib() {
  local p=$LIB/$1
  if [[ -n ${HOME-} && $p == "$HOME"/* && ${p#"$HOME"/} =~ ^[A-Za-z0-9_./=:,@%+-]+$ ]]; then echo "~/${p#"$HOME"/}"; else quoted "$p"; fi
}

# program NAME [VAR=VALUE...]: awk with lib/NAME.awk and its variables, as a step of a line; the ones that share the functions of
# common.awk count bytes
program() {
  local name=$1 v out=awk
  case $1 in allocation | fields | table) ;; *) out='env LC_ALL=C awk' ;; esac
  shift
  for v; do out+=" $(quoted -v "${v//\\/\\\\}")"; done
  case $out in env*) out+=" -f $(lib common.awk)" ;; esac
  printf '%s -f %s\n' "$out" "$(lib "$name.awk")"
}

# listed LIST LINE: LINE, whose output is the records of LIST, is printed and run, on a terminal with the table of LIST as its last
# step, else with the colours alone where they are asked for; a copy of the records goes to the file KEPT, else to the cache of
# CACHED, which keeps the last answer when LINE fails without a record
listed() {
  local line=$2 rc=0 plain= copy=$KEPT
  local -a vars=()
  [ ! -t 1 ] || vars=("list=$1")
  ! colored 1 || vars+=(color=1)
  if [ ${#vars[@]} -gt 0 ]; then line+=" | $(program table "${vars[@]}")"; else plain=1; fi
  if [ -z "$copy" ] && [ -n "$CACHED" ] && mkdir -p "$CACHE_DIR" 2>/dev/null; then copy=$(mktemp "$CACHE_DIR/.$CACHED.XXXXXX" 2>/dev/null) || copy=; fi
  if [ -z "$plain" ]; then SLURMCTL_KEEP=$copy asked "$line" </dev/null || rc=$?
  elif [ -n "$copy" ]; then asked "$line" </dev/null | tee "$copy" || rc=$?
  else asked "$line" </dev/null || rc=$?; fi
  if [ -z "$KEPT" ] && [ -n "$copy" ]; then
    { [ $rc = 0 ] || [ -s "$copy" ]; } && mv -f "$copy" "$CACHE_DIR/$CACHED.tsv" 2>/dev/null || rm -f "$copy"
  fi
  return $rc
}
