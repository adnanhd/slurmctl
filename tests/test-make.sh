#!/usr/bin/env bash
# make install and uninstall take PREFIX as written: its space, quotes, &, backslash and | split and run nothing.
. "$(dirname "$0")/lib.sh"
sandbox
prefix="$SANDBOX/pre fix ' \" & \\ |"
make -s -C "$ROOT" install PREFIX="$prefix" >"$SANDBOX/out" 2>&1
same "install into an odd prefix exits 0" "0" "$?$(cat "$SANDBOX/out")"
same "the installed command runs from there" "$("$S" --version)" "$("$prefix/bin/slurmctl" --version 2>&1)"
same "the man page is there" "$(cat "$ROOT/man/slurmctl.1")" "$(cat "$prefix/share/man/man1/slurmctl.1" 2>&1)"
same "the settings page is there" "$(cat "$ROOT/man/slurmctl.5")" "$(cat "$prefix/share/man/man5/slurmctl.5" 2>&1)"
same "nothing beside the prefix" "pre fix ' \" & \\ |" "$(ls "$SANDBOX" | grep '^pre')"
make -s -C "$ROOT" uninstall PREFIX="$prefix" >"$SANDBOX/out" 2>&1
same "uninstall exits 0" "0" "$?$(cat "$SANDBOX/out")"
same "uninstall leaves no file there" "" "$(find "$prefix" -type f -o -type l)"
finish
