#!/usr/bin/env bash
# The help, the man page, the site and the README come from lib/spec.tsv and lib/defaults.toml, and match them.
set -u
. "$(dirname "$0")/lib.sh"
sandbox

out=$("$S" --help) && rc=0 || rc=$?
check "--help exits 0" test "$rc" -eq 0
check "--help reaches no Slurm command" test ! -s "$STUB_LOG"
check "help starts in the systemctl layout" has "$out" "slurmctl [OPTION...] COMMAND ..."
check "help ends with the man page line" has "$out" "See the slurmctl(1) man page for details."
same "help after a command is the same help" "$out" "$("$S" list jobs --help)"
"$S" >/dev/null 2>&1 && rc=0 || rc=$?
check "no command is a usage error" test "$rc" -eq 2
"$S" frobnicate 2>/dev/null && rc=0 || rc=$?
check "an unknown command is a usage error" test "$rc" -eq 2
"$S" list config --bogus 2>/dev/null && rc=0 || rc=$?
check "an unknown option is a usage error" test "$rc" -eq 2

# make docs, run in a copy, writes the page's commands, options and settings from the spec and the defaults, then the man
# page and the site from the page with pandoc, and they are the committed files
check "pandoc is installed" command -v pandoc
copy=$SANDBOX/copy
mkdir -p "$copy"
cp -r "$ROOT/docs" "$ROOT/lib" "$ROOT/man" "$ROOT/site" "$ROOT/Makefile" "$copy/"
make -s -C "$copy" docs >"$SANDBOX/make.out" 2>"$SANDBOX/make.err" && rc=0 || rc=$?
check "make docs exits 0" test "$rc" -eq 0
same "make docs prints nothing" "" "$(cat "$SANDBOX/make.out" "$SANDBOX/make.err")"
same "docs/slurmctl.rst is current" "$(cat "$copy/docs/slurmctl.rst")" "$(cat "$ROOT/docs/slurmctl.rst")"
same "man page is current" "$(cat "$copy/man/slurmctl.1")" "$(cat "$ROOT/man/slurmctl.1")"
same "site page is current" "$(cat "$copy/site/slurmctl/index.html")" "$(cat "$ROOT/site/slurmctl/index.html")"
make -s -C "$copy" docs >/dev/null 2>&1
same "a second make docs changes nothing" "$(cat "$copy/man/slurmctl.1" "$copy/docs/slurmctl.rst")" \
  "$(cat "$ROOT/man/slurmctl.1" "$ROOT/docs/slurmctl.rst")"
same "README help is current" "$out" "$(sed -n '/^<!-- help -->$/,/^<!-- \/help -->$/p' "$ROOT/README.md" | sed '1,2d;$d' | sed '$d')"

# every option a synopsis lists has an opt line, and every opt line is used by a command or before one
spec_opts=$(awk -F'\t' '$1 == "cmd" { s = $3; while (match(s, /\[-[-A-Za-z]+/)) { print substr(s, RSTART + 1, RLENGTH - 1); s = substr(s, RSTART + RLENGTH) } }' "$ROOT/lib/spec.tsv" | sort -u)
for o in $spec_opts; do
  check "synopsis option $o has an opt line" grep -qP "^opt\t([^\t]* )?$o( |\t)" "$ROOT/lib/spec.tsv"
done
for o in $(awk -F'\t' '$1 == "opt" { split($2, s, " "); print s[1] }' "$ROOT/lib/spec.tsv"); do
  case $o in -h | -V | -C | -n) continue ;; esac
  check "opt $o is in a synopsis" grep -qP "^cmd\t.*\[$o( |\])" "$ROOT/lib/spec.tsv"
done

conf=$("$S" list config)
for k in $(SLURMCTL_HOME=$ROOT bash -c '. "$SLURMCTL_HOME/lib/core.sh"; toml_read "$SLURMCTL_HOME/lib/defaults.toml"' | cut -f1); do
  check "list config prints $k" grep -q "^$k	" <<<"$conf"
done
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[usage]\ncpu_low = 0.9\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
same "a user setting overrides the default, with its origin" \
  "usage.cpu_low	0.9	$XDG_CONFIG_HOME/slurmctl/config.toml" "$("$S" list config | grep '^usage.cpu_low')"
printf 'broken line\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
"$S" list config >/dev/null 2>&1 && rc=0 || rc=$?
check "a bad settings line is a usage error" test "$rc" -eq 2
finish
