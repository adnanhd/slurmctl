#!/usr/bin/env bash
# The bash and fish completions offer what the parser takes, and only that.
# Only the completion files are sourced; slurmctl itself never runs.
set -u
source "$(dirname "$0")/lib.sh"
sandbox

# bash: words offered for the command line $1 (a trailing space means a new word)
bash_offer() {
  bash --norc --noprofile -c '
    _init_completion() { cur=${COMP_WORDS[COMP_CWORD]}; prev=${COMP_WORDS[COMP_CWORD-1]}
                         words=("${COMP_WORDS[@]}"); cword=$COMP_CWORD; }
    source "$1"
    COMP_LINE=$2; read -ra COMP_WORDS <<<"$COMP_LINE"
    [[ $COMP_LINE == *" " ]] && COMP_WORDS+=("")
    COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
    _slurmctl
    printf "%s " "${COMPREPLY[@]}"' _ "$ROOT/completions/slurmctl.bash" "$1"
}

# fish: words offered for the command line $1
fish_offer() {
  command -v fish >/dev/null || { echo SKIP; return; }
  timeout 20 fish -c 'source $argv[1]; complete -C $argv[2]' \
    "$ROOT/completions/slurmctl.fish" "$1" </dev/null | cut -f1 | tr '\n' ' '
}

FILTERS="--failed --completed --running --pending --cancelled --timeout --node-fail --retryable --since --until"

for shell in bash fish; do
  offer=${shell}_offer
  if [ "$($offer 'slurmctl ')" = SKIP ]; then echo "skip  $shell: not installed"; continue; fi
  check "$shell: subcommands include info and jobs" has_all "$($offer 'slurmctl ')" info jobs nodes list
  check "$shell: submit no longer offers sbatch's --array" has_none "$($offer 'slurmctl submit --')" --array
  check "$shell: submit keeps its own options" has_all "$($offer 'slurmctl submit --')" --after --wrap
  check "$shell: list offers --list --node-fail --retryable" \
    has_all "$($offer 'slurmctl list --')" --list --node-fail --retryable
  check "$shell: status offers --retryable --since --until" \
    has_all "$($offer 'slurmctl status --')" --retryable --since --until
  check "$shell: cancel offers every state filter" has_all "$($offer 'slurmctl cancel --')" $FILTERS
  check "$shell: history offers --retryable" has_all "$($offer 'slurmctl history --')" --retryable
  check "$shell: watch offers no --no-out/--no-err" \
    has_none "$($offer 'slurmctl watch --')" --no-out --no-err
  check "$shell: tail keeps --no-out/--no-err, not the internal --viewer" \
    eval 'has_all "$($offer "slurmctl tail --")" --no-out --no-err && has_none "$($offer "slurmctl tail --")" --viewer'
  check "$shell: nodes offers --jobs --list --raw" has_all "$($offer 'slurmctl nodes --')" --jobs --list --raw
  check "$shell: info offers what nodes does" has_all "$($offer 'slurmctl info --')" --jobs --list --raw --group-by
  check "$shell: jobs offers --list --raw, not --jobs again" \
    eval 'has_all "$($offer "slurmctl jobs --")" --list --raw && has_none "$($offer "slurmctl jobs --")" --jobs'
  check "$shell: usage offers --unit" has_all "$($offer 'slurmctl usage --')" --unit
done
check "bash: --unit completes its values" has_all "$(bash_offer 'slurmctl usage --unit ')" hours minutes seconds percent
check "no Slurm command ran while completing" no_stub_called
finish
