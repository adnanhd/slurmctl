#!/usr/bin/env bash
# The cache folder is SLURMCTL_CACHE_DIR, else SDMR_CACHE_HOME/slurmctl, else XDG_CACHE_HOME/slurmctl, else ~/.cache/slurmctl.
set -u
. "$(dirname "$0")/lib.sh"
sandbox

# cache [VAR=VALUE...]: the dirs.cache record of list config with those variables set
cache() { env -u XDG_CACHE_HOME "$@" "$S" list config | grep '^dirs\.cache'; }

same "unset, the cache is under HOME" "dirs.cache	$HOME/.cache/slurmctl	" "$(cache)"
same "XDG_CACHE_HOME comes before the default" "dirs.cache	/x/slurmctl	" "$(cache XDG_CACHE_HOME=/x)"
same "SDMR_CACHE_HOME comes before XDG_CACHE_HOME, with the origin sdmr" \
  "dirs.cache	/r/slurmctl	sdmr" "$(cache XDG_CACHE_HOME=/x SDMR_CACHE_HOME=/r)"
same "SLURMCTL_CACHE_DIR comes before SDMR_CACHE_HOME" \
  "dirs.cache	/e	SLURMCTL_CACHE_DIR" "$(cache XDG_CACHE_HOME=/x SDMR_CACHE_HOME=/r SLURMCTL_CACHE_DIR=/e)"
same "a relative SDMR_CACHE_HOME is ignored" "dirs.cache	/x/slurmctl	" "$(cache XDG_CACHE_HOME=/x SDMR_CACHE_HOME=r/c)"
same "the state folder does not read SDMR_CACHE_HOME" "dirs.state	$XDG_STATE_HOME/slurmctl	" \
  "$(SDMR_CACHE_HOME=/r "$S" list config | grep '^dirs\.state')"
finish
