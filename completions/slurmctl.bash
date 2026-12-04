# bash completion of slurmctl: the candidates come from `slurmctl complete`.
_slurmctl() {
  local line=${COMP_LINE:0:COMP_POINT} cur=${COMP_WORDS[COMP_CWORD]} out rc word prefix c
  local -a words
  IFS=' ' read -ra words <<<"$line"
  [[ $line == *' ' ]] && words+=('')
  out=$("${words[0]}" complete -- "${words[@]:1}" 2>/dev/null) && rc=0 || rc=$?
  COMPREPLY=()
  if [ "$rc" -eq 3 ]; then compopt -o default; return; fi
  word=${words[-1]}
  # bash splits KEY=VALUE at "="; its current word is then only the part after the last break
  prefix=${word%"$cur"}
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    COMPREPLY+=("${c#"$prefix"}")
    [[ $c == *= ]] && compopt -o nospace
  done <<<"$out"
}
complete -F _slurmctl slurmctl
