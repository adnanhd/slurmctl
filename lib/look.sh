# look: how a line that is printed and run stands on the terminal. The same text stands in sdmr, schlenk and slurmctl, and
# recordkit has it in Rust; the examples in tests/look, the same in each of them, hold them together.

# LOOK: the SGR codes of a heading, of the heading of a step that deletes, of the program, an option, an operator and a quoted text of
# a command, and of what is dim: the folder of a path, the end of a long hash and the \ of a break; an empty one leaves it plain
declare -A LOOK=([heading]='1;32' [remove]='1;31' [program]=1 [option]=34 [operator]='1;33' [string]=36 [dim]=2)

# look LINE WIDTH COLOUR [KIND]: LOOKED, LINE as it stands on a terminal of WIDTH columns, 0 for no edge, and SHOWN, the same with the
# colours of LOOK when COLOUR is 1. A shell runs LOOKED as it runs LINE. KIND is heading, or remove for that of a step that deletes.
#
# LINE is cut into tokens: K, G, T and P are the kind of each, the blanks before it, its text and that in its colours, W its columns, C
# the column where it begins when all stands on one row, M the last token of the group that it opens, else itself, and L what a break
# before it parts: 1 two commands, 2 two pipes at && or ||, 3 two commands of a pipe, 4 two words, 5 what stays together.
look() {
  local LC_ALL=C width=$(($2 ? $2 : 10**11)) colour=$3 rest='' next=1 n=0 gap='' goes='' program=1 last='' p='' w q t op at=2 fresh=1 rows=0
  local stop=$' \t\n;&|<>()' operator='^(&&|\|\||\|&|;;?&?|[|&])' assignment='^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?='
  local redirection='^([0-9]*|\{[A-Za-z_][A-Za-z0-9_]*\})(&>>|&>|<<<|<<-?|<>|>>|>\||[<>]&([0-9]+-?|-)?|[<>])'
  local -a pieces=() opened=() K=() G=() T=() P=() W=() C=() M=() L=()
  LOOKED='' SHOWN=''
  if [ "${4:-command}" != command ]; then look_paint "$4" "$1"; LOOKED=$1 SHOWN=$p; return; fi
  mapfile -t -d ' ' pieces <<<"$1"
  pieces[-1]=${pieces[-1]%$'\n'} rest=${pieces[0]}
  while [ -n "$rest" ] || look_more; do
    if [[ $rest == [[:blank:]]* ]]; then gap+=${rest:0:1} rest=${rest:1}
    elif [[ $rest == $'\\\n'* ]]; then goes=1 rest=${rest:2} # a line that goes on is one line, and the blanks around its end are one blank
    elif [[ $rest == $'\n'* && $last == join ]]; then goes=1 gap=' ' rest=${rest:1} # so does one that ends with an operator
    elif [[ $rest == $'\n'* ]]; then gap='' goes='' program=1 rest=${rest:1}; look_token end $'\n' plain
    elif [[ $rest == '#'* && ( -n $gap || $last != word ) ]]; then
      while [[ $rest != *$'\n'* ]] && look_more; do :; done
      t=${rest%%$'\n'*} rest=${rest:${#t}}
      look_token note "$t" plain
    elif [[ $rest != '&>'* && $rest =~ $operator ]]; then
      op=${BASH_REMATCH[0]} program=1 rest=${rest:${#op}} t=stop
      [[ $op != *'|'* && $op != '&&' ]] || t=join
      look_token "$t" "$op" operator
    elif [[ $rest =~ $redirection ]]; then
      op=${BASH_REMATCH[0]} t=word
      if [[ ${BASH_REMATCH[2]} == '<<' || ${BASH_REMATCH[2]} == '<<-' ]]; then # the body of a here-document begins at a line end, so all from here on stays as it is
        while look_more; do :; done
        look_token rest "$rest" plain
        break
      fi
      [[ $op != *[\<\>\&\|] ]] || t=redirection # one to a descriptor takes no word
      rest=${rest:${#op}}
      look_token "$t" "$op" operator
    elif [[ $rest == [\(\)]* || -n $program && $rest == [\{\}]* && ( ${#rest} -eq 1 || ${rest:1:1} == [$stop] ) ]]; then
      op=${rest:0:1} rest=${rest:1} program=1
      if [[ $op == [\(\{] ]]; then opened+=("$n"); look_token open "$op" operator; continue; fi
      look_token close "$op" operator
      if [ ${#opened[@]} -gt 0 ]; then M[opened[-1]]=$((n - 1)) program=''; unset 'opened[-1]'; fi # else it ends a pattern of case
    else
      look_word
      if [ -n "$program" ] && [ "$last" != redirection ]; then
        case $w in
          '!' | if | then | elif | else | while | until | do | time) ;;
          fi | done | esac | for | case | select | function | -?*) program='' ;;
          *) [[ $w =~ $assignment ]] || { program='' p=''; look_paint program "$w"; } ;;
        esac
      fi
      look_token word "$w"
    fi
  done
  [ "$n" -eq 0 ] || look_lay 1 0 $((n - 1)) 2 2 4
}

# look_more: the next piece of the line, after the blank before it, goes to the end of rest
look_more() {
  [ "$next" -lt ${#pieces[@]} ] || return 1
  rest+=" ${pieces[next]}" next=$((next + 1))
}

# look_token KIND TEXT [COLOUR]: one more token, in COLOUR, else as p has it
look_token() {
  local text=${2%%$'\n'*} level=4
  if [ $# -eq 3 ]; then p=''; look_paint "$3" "$2"; fi
  [ -z "$goes" ] || gap=${gap:0:1}
  text=${text//[$'\x80'-$'\xbf']/}
  K[n]=$1 G[n]=$gap T[n]=$2 P[n]=$p W[n]=${#text} C[n]=0 M[n]=$n
  if [ "$n" -gt 0 ]; then
    text=${T[n-1]}
    C[n]=$((C[n-1] + W[n-1] + ${#gap}))
    [[ $text != *$'\n'* ]] || C[n]=$((C[n] + 10**12)) # nothing that follows a line end fits on its row
    if [[ $1 == end || $last == @(end|stop) ]]; then level=1
    elif [ "$1" = join ]; then level=2; [[ $2 != '|' && $2 != '|&' ]] || level=3
    elif [[ -z $gap || $1 == note || $last == @(join|redirection) || $last$1 == wordword && $text == -?* && $text != *=* && $2 != -* ]]; then level=5; fi
  fi
  L[n]=$level last=$1 n=$((n + 1)) gap='' goes=''
}

# look_word: w, the word that rest begins with, up to a blank or an operator outside of quotes, taken from it, and p, w in its colours
look_word() {
  local plain='' option='' style
  w='' p=''
  while :; do
    t=${rest%%[$stop\'\"\`\\\$]*} plain+=$t rest=${rest:${#t}} q=''
    case $rest in
      \\*) [ ${#rest} -gt 1 ] || look_more || :; plain+=${rest:0:2} rest=${rest:2}; continue ;;
      [\'\"]* | \$[\'\"]*) style=string; look_quote ;;
      \`* | \$[\(\{]*) style=''; look_quote ;;
      \$*) plain+=\$ rest=${rest:1}; continue ;;
      \(*) if [ -n "$w$plain" ]; then style='' q=\( rest=${rest:1}; look_past \); fi ;; # an array, a pattern or the name of a function
    esac
    if [[ -z $w && $plain == -* && $plain$q != - ]]; then
      t=${plain%%=*}
      if [ "$t" = "$plain" ]; then option=1; else t+='='; fi
      w=$t plain=${plain:${#t}}
      look_paint option "$t"
    fi
    look_paths "$plain"
    w+=$plain$q plain=''
    [ -n "$q" ] || break
    if [ -n "$style" ]; then look_hash "$q" string; else p+=$q; fi
  done
  if [ -n "$option" ]; then p=''; look_paint option "$w"; fi
}

# look_quote: the quoted text or the substitution that rest begins with, or else its first character, goes from rest to q
look_quote() {
  local begin=${rest:0:1}
  [[ $rest != \$[\'\"\(\{]* ]] || begin=${rest:0:2}
  q+=$begin rest=${rest:${#begin}}
  case $begin in
    \$\() look_past \) ;;
    \$\{) look_past \} ;;
    \$\") look_past \" ;;
    [\'\"\`] | \$\') look_past "$begin" ;;
  esac
}

# look_past END: the text up to END and END go from rest to q. A \ takes the next character along, but for ' alone; a substitution goes
# whole, and in one a quoted text and what stands in ( )
look_past() {
  while [ -n "$rest" ] || look_more; do
    case $1 in \') t=${rest%%\'*} ;; \$\') t=${rest%%[\'\\]*} ;; *) t=${rest%%[\'\"\`\\\$\(\)\}]*} ;; esac
    q+=$t rest=${rest:${#t}}
    case $rest in
      '') ;;
      "${1: -1}"*) q+=${rest:0:1} rest=${rest:1}; return ;;
      \\*) [ ${#rest} -gt 1 ] || look_more || :; q+=${rest:0:2} rest=${rest:2} ;;
      \`* | \$[\(\{]*) look_quote ;;
      *)
        if [[ $1 == [\)\}] && $rest == @([\'\"]|\$\')* ]]; then look_quote
        else
          t=${rest:0:1} q+=${rest:0:1} rest=${rest:1}
          [ "$1$t" != ')(' ] || look_past \)
        fi ;;
    esac
  done
}

# look_paint STYLE TEXT: TEXT in the colour of STYLE goes to the end of p
look_paint() {
  if [ "$colour" = 1 ] && [ -n "${LOOK[$1]-}" ] && [ -n "$2" ]; then p+=$'\e['"${LOOK[$1]}m$2"$'\e[0m'; else p+=$2; fi
}

# look_hash TEXT STYLE: TEXT in STYLE goes to the end of p, but for the digits of a hash of 32 or more after its first seven: dim
look_hash() {
  local text=$1 hash='(^|\\[A-Za-z]|[^0-9A-Za-z\\])([0-9a-f]{7})([0-9a-f]{25,})(|[^0-9A-Za-z].*)$'
  while [ ${#text} -ge 32 ] && [[ $text =~ $hash ]]; do
    look_paint "$2" "${text:0:${#text}-${#BASH_REMATCH[3]}-${#BASH_REMATCH[4]}}"
    look_paint dim "${BASH_REMATCH[3]}"
    text=${BASH_REMATCH[4]}
  done
  look_paint "$2" "$text"
}

# look_paths TEXT: TEXT, which is outside of quotes, goes to the end of p, the folder of each path dim. A = and a comma end a path, a \
# takes the next character along
look_paths() {
  local text=$1 path folder part='^(\\.|[^=,\\])+'
  while [ -n "$text" ]; do
    if [[ $text =~ $part ]]; then path=${BASH_REMATCH[0]}; else path=${text:0:1}; fi
    folder=${path%"${path##*[!/]}"}
    if [[ $folder == */* ]]; then folder=${folder%/*}/; else folder=''; fi
    look_paint dim "$folder"
    look_hash "${path:${#folder}}" plain
    text=${text:${#path}}
  done
}

# look_fits I J [COLUMN]: whether the tokens I to J fit on the row, or on one that begins at COLUMN, with what stands close after them
# and, when more comes, a \
look_fits() {
  local j=$2 column=$at
  while [[ $((j + 1)) -lt $n && ( ${K[j+1]} == close || -z ${G[j+1]} && ${K[j+1]} != @(join|end) ) ]]; do j=$((j + 1)); done
  if [ $# -eq 3 ]; then column=$3; elif [ $fresh -eq 0 ]; then column=$((at + ${#G[$1]})); fi
  [ $((column + C[j] - C[$1] + W[j] + 2 * (j + 1 < n))) -le "$width" ]
}

# look_put I J: the tokens I to J go onto the row
look_put() {
  local k blanks
  for ((k = $1; k <= $2; k++)); do
    if [ $fresh -eq 1 ]; then printf -v blanks '%*s' "$at" ''; else blanks=${G[k]} at=$((at + ${#G[k]})); fi
    LOOKED+=$blanks${T[k]} SHOWN+=$blanks${P[k]} fresh=0 at=$((at + W[k]))
    if [[ ${T[k]} == *$'\n'* ]]; then blanks=${T[k]##*$'\n'} blanks=${blanks//[$'\x80'-$'\xbf']/} at=${#blanks} rows=$((rows + 1)); fi
  done
}

# look_turn COLUMN [end]: the next row, which begins at COLUMN, behind a \ or, with end, a line end of the line itself
look_turn() {
  if [ $# -eq 1 ]; then p=''; look_paint dim \\; LOOKED+=' \' SHOWN+=" $p"; fi
  LOOKED+=$'\n' SHOWN+=$'\n' at=$1 fresh=1 rows=$((rows + 1))
}

# look_lay LEVEL I J COLUMN ROW STEP: the tokens I to J on the row where they fit, else part by part, broken at LEVEL. A command begins
# at COLUMN, the row of an operator two further in, and the words of a command that is broken STEP further in than ROW, where its row
# begins
look_lay() {
  local a=$2 b first=$2 row=$5 was=$rows column
  if look_fits "$2" "$3"; then look_put "$2" "$3"; return; fi
  if [ "$1" -eq 4 ] && [ "${K[a]}" = join ]; then look_put "$a" "$a"; a=$((a + 1)) first=$a; fi
  while [ "$a" -le "$3" ]; do
    if [ "${K[a]}" = end ]; then look_turn "$4" end; a=$((a + 1)) first=$a; continue; fi
    b=${M[a]}
    while [ "$b" -lt "$3" ] && [ "${L[b+1]}" -gt "$1" ]; do b=${M[b+1]}; done
    if [ "$a" -gt "$first" ]; then
      case $1 in 1) column=$4 ;; 4) column=$((row + $6)) ;; *) row=$(($4 + 2)) column=$row ;; esac
      if [[ $1 -eq 2 || $1 -lt 4 && $rows -gt $was ]] || { ! look_fits "$a" "$b" &&
        { [ "$1" -lt 4 ] || look_fits "$a" "$b" "$column" || [ $((at + 2)) -gt "$width" ]; }; }; then look_turn "$column"; fi
    fi
    was=$rows
    if [ "$1" -lt 4 ]; then look_lay $(($1 + 1)) "$a" "$b" "$4" "$row" "$6"
    elif [ "${M[a]}" -gt "$a" ] && ! look_fits "$a" "$b"; then # a group, whose commands stand below one another
      look_put "$a" "$a"
      column=$((at + ${#G[a+1]}))
      look_lay 1 $((a + 1)) $((M[a] - 1)) "$column" "$column" 2
      look_put "${M[a]}" "$b"
    else look_put "$a" "$b"; fi
    a=$((b + 1))
  done
}
