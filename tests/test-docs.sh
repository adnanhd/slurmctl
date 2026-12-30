#!/usr/bin/env bash
# The help comes from lib/spec.tsv; the manual, the site and the README match the help and docs/.
set -u
. "$(dirname "$0")/lib.sh"
sandbox

out=$("$S" --help) && rc=0 || rc=$?
check "--help exits 0" test "$rc" -eq 0
check "--help reaches no Slurm command" test ! -s "$STUB_LOG"
check "help starts in the systemctl layout" has "$out" "slurmctl [OPTION...] COMMAND [ARG...]"
check "help ends with the man page line" has "$out" "See the slurmctl(1) man page for details."
check "help after a command is its own help" has "$("$S" list jobs --help)" "See the slurmctl-list(1) man page for details."
"$S" >/dev/null 2>&1 && rc=0 || rc=$?
check "no command is a usage error" test "$rc" -eq 2
"$S" frobnicate 2>/dev/null && rc=0 || rc=$?
check "an unknown command is a usage error" test "$rc" -eq 2
"$S" list config --bogus 2>/dev/null && rc=0 || rc=$?
check "an unknown option is a usage error" test "$rc" -eq 2

# the man pages and the site are what the help and docs/*.rst make
check "pandoc is installed" command -v pandoc
copy=$SANDBOX/copy
mkdir -p "$copy"
cp -r "$ROOT/slurmctl" "$ROOT/docs" "$ROOT/lib" "$ROOT/man" "$ROOT/site" "$copy/"
# the foot of a page names the version it was made with, which every commit changes
sed -n 's/^\.TH "SLURMCTL" "1" "[^"]*" "slurmctl \([^"]*\)".*/\1/p' "$ROOT/man/slurmctl.1" | sed 's/\\-/-/g' >"$copy/VERSION"
pages=$(python3 -B "$copy/docs/pages.py" check 2>&1) && rc=0 || rc=$?
same "pages.py check finds nothing" "0" "$rc$pages"
same "README help is current" "$out" "$(sed -n '/^<!-- help -->$/,/^<!-- \/help -->$/p' "$ROOT/README.md" | sed '1,2d;$d' | sed '$d')"

# every option a synopsis lists has an opt line, and every opt line is used by a command or before one
spec_opts=$(awk -F'\t' '$1 == "cmd" { s = $3; while (match(s, /\[-[-A-Za-z]+/)) { print substr(s, RSTART + 1, RLENGTH - 1); s = substr(s, RSTART + RLENGTH) } }' "$ROOT/lib/spec.tsv" | sort -u)
for o in $spec_opts; do
  check "synopsis option $o has an opt line" grep -qP "^opt\t([^\t]* )?$o( |\t)" "$ROOT/lib/spec.tsv"
done
for o in $(awk -F'\t' '$1 == "opt" { split($2, s, " "); print s[1] }' "$ROOT/lib/spec.tsv"); do
  case $o in --color* | -h | -V | -C | -n | -v) continue ;; esac
  check "opt $o is in a synopsis" grep -qP "^cmd\t.*\[$o( |\])" "$ROOT/lib/spec.tsv"
done

conf=$("$S" list config)
for k in $(SLURMCTL_HOME=$ROOT bash -c '. "$SLURMCTL_HOME/lib/core.sh"; toml_read "$SLURMCTL_HOME/lib/defaults.toml"' | cut -f1); do
  check "list config prints $k" grep -q "^$k	" <<<"$conf"
done
# the line of a list names a setting only where it is not the shipped one, which the program of the list has too
for k in jobs:active jobs:failed nodes:free usage:cpu_low usage:mem_low usage:gpu_low usage:spike usage:min_elapsed allocation:tres; do
  key=${k/:/.} name=${k#*:}
  [ "$name" != free ] || key=nodes.free_states
  same "lib/${k%:*}.awk has the default of $key" "$(cut -f2 <<<"$(grep "^$key	" <<<"$conf")")" \
    "$(sed -n "s/.*[ ;]$name = given($name, \([^)]*\)).*/\1/p; s/^ *if ($name == \"\") $name = \"\(.*\)\"\$/\1/p" "$ROOT/lib/${k%:*}.awk")"
done
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[usage]\ncpu_low = 0.9\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
same "a user setting overrides the default, with its origin" \
  "usage.cpu_low	0.9	$XDG_CONFIG_HOME/slurmctl/config.toml" "$("$S" list config | grep '^usage.cpu_low')"
printf 'broken line\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
"$S" list config >/dev/null 2>&1 && rc=0 || rc=$?
check "a bad settings line is a usage error" test "$rc" -eq 2
finish
