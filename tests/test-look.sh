#!/usr/bin/env bash
# The look of a line, against the examples of tests/look: NAME.in has the width of the terminal, 1 or 0 for the colours, the kind
# and then the line, NAME.out what look makes of it; without its colours that is the text that runs.
set -u
. "$(dirname "$0")/lib.sh"
. "$ROOT/lib/look.sh"
for f in "$ROOT"/tests/look/*.in; do
  name=${f##*/} name=${name%.in}
  { IFS=' ' read -r width colour kind; IFS= read -r -d '' line; } <"$f"
  look "${line%$'\n'}" "$width" "$colour" "$kind"
  same "$name" "$(<"${f%.in}.out")" "$SHOWN"
  same "$name runs as it is shown" "$(sed 's/\x1b\[[0-9;]*m//g' <<<"$SHOWN")" "$LOOKED"
done
finish
