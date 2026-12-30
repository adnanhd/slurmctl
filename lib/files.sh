# files.sh [ID...]: the log files that are there, ID.STREAM TAB SIZE TAB MODIFIED TAB FILE of each line ID TAB STATE TAB END TAB STREAM
# TAB FILE of logs.awk; \001 in FILE stands for any text. A file that several streams share is listed for the first. With ids, each a
# job, a task or a stream, their files alone, and an error for one without a file. slurmctl runs it with bash.
set -uo pipefail

# glob_of FILE: FILE as a glob, its text matched as written and each byte \001 as *
glob_of() { S=$1 awk 'BEGIN { s = ENVIRON["S"]; gsub(/[][\\*?(]/, "\\\\&", s); gsub(/\001/, "*", s); printf "%s", s }'; }

# wanted NAME ID...: whether NAME is one of the ids, a stream of one or a task of a job among them
wanted() {
  local name=$1 a
  shift
  [ $# -gt 0 ] || return 0
  for a; do
    case $name in "$a" | "$a".*) return 0 ;; "$a"_*) [[ ! $a =~ ^[0-9]+$ ]] || return 0 ;; esac
  done
  return 1
}

names=() files=()
while IFS=$'\t' read -r id _ _ stream file; do
  wanted "$id.$stream" "$@" || continue
  if [[ $file != *$'\001'* ]]; then names+=("$id.$stream") files+=("$file"); continue; fi
  while IFS= read -r f; do names+=("$id.$stream") files+=("$f"); done < <(compgen -G "$(glob_of "$file")")
done
declare -A size=() time=() listed=()
if [ ${#files[@]} -gt 0 ]; then
  while IFS=$'\t' read -r f s t; do size[$f]=$s time[$f]=$t; done < <(printf '%s\0' "${files[@]}" | sort -zu |
    xargs -0 -r sh -c 'exec find "$@" -maxdepth 0 -type f -printf "%p\t%s\t%TY-%Tm-%Td %TH:%TM\n" 2>/dev/null' sh)
fi
rows=()
for i in "${!files[@]}"; do
  f=${files[i]}
  [ -n "${size[$f]+set}" ] && [ -z "${listed[$f]+set}" ] || continue
  listed[$f]=1 rows+=("${names[i]}")
  printf '%s\t%s\t%s\t%s\n' "${names[i]}" "${size[$f]}" "${time[$f]}" "$f"
done
rc=0
for a; do
  for i in ${rows[@]+"${rows[@]}"}; do ! wanted "$i" "$a" || continue 2; done
  echo "slurmctl: list logs: no logs of $a" >&2
  rc=1
done
exit $rc
