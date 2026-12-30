# cluster.sh: nodes, partitions, QOS, accounts and the limits of accounts.

cmd_list_nodes() {
  parse_args "list nodes" "$@"
  local -a part=(-a) keep=() vars=()
  local s a rc=0 bad=0 st=${OPT[state]-}
  # only a list of every node is kept for completion and for the checks of node names
  [ -z "${OPT[partition]-}${OPT[state]-}" ] && [ ${#ARGS[@]} -eq 0 ] || CACHED=
  [ -z "${OPT[partition]-}" ] || { check_values "list nodes" partitions "${OPT[partition]}"; part=(-p "${OPT[partition]}"); }
  for s in ${st//,/ }; do
    conf_list nodes.states | STATE=${s,,} awk 'index($0, ENVIRON["STATE"]) == 1 { f = 1 } END { exit !f }' ||
      usage_error "list nodes: no state $s$(conf_list nodes.states | nearest "$s")"
  done
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    if known nodes "$a"; then keep+=("$a"); else say "list nodes: no node $a$(cached nodes | nearest "$a")"; bad=1; fi
  done
  [ ${#ARGS[@]} -eq 0 ] || [ ${#keep[@]} -gt 0 ] || return 1
  [ ${#keep[@]} -eq 0 ] || vars+=("nodes=${keep[*]}")
  [ -z "$st" ] || vars+=("state=${st,,}")
  [ "${CONF[nodes.free_states]}" = "${DEF[nodes.free_states]}" ] || vars+=("free=${CONF[nodes.free_states]:--}")
  heading "list the nodes"
  # sinfo takes -a, for the hidden partitions too, or -p, not both
  listed nodes "{ scontrol -a -d show node -o || echo scontrol failed; $(quoted sinfo "${part[@]}" -N -h -o '%N|%P|%T|%E'); } | $(program nodes ${vars[@]+"${vars[@]}"}) | sort -k1,1V" || rc=$?
  return $((rc ? rc : bad))
}

cmd_list_partitions() {
  parse_args "list partitions" "$@"
  heading "list the partitions"
  listed partitions "$(quoted sinfo -a -h -s -o '%R|%a|%l|%F|%C') | $(quoted tr '|' '\t') | sort -k1,1"
}

# my_assocs FIELDS: the call for the fields FIELDS of the associations of the user, one line each, joined by |
my_assocs() { quoted sacctmgr -n -P show assoc "user=$USER" "format=$1"; }

cmd_list_qos() {
  parse_args "list qos" "$@"
  local names
  heading "find the qos of $USER"
  names=$(asked "$(my_assocs qos)" </dev/null | tr ',' '\n' | sed '/^$/d' | sort -u | paste -sd,)
  [ -n "$names" ] || return 0
  heading "list their limits"
  listed qos "$(quoted sacctmgr -n -P show qos "$names" format=Name,Priority,MaxWall,MaxTRESPU,MaxTRESPA,MaxJobsPU,MaxSubmitPU,GrpTRES) | $(program fields) | sort -k1,1"
}

cmd_list_accounts() {
  parse_args "list accounts" "$@"
  heading "list the accounts of $USER"
  listed accounts "$(my_assocs account,cluster) | $(quoted tr '|' '\t') | sort -u"
}

cmd_list_allocation() {
  parse_args "list allocation" "$@"
  local accounts assocs parts qos fs group line a rc=0 bad=0
  local -a keep=() vars=()
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    if known accounts "$a"; then keep+=("$a"); else say "list allocation: no account $a$(cached accounts | nearest "$a")"; bad=1; fi
  done
  [ ${#ARGS[@]} -eq 0 ] || [ ${#keep[@]} -gt 0 ] || return 1
  # the calls for the limits name the accounts, and the QOS that the user may submit with or a partition has
  heading "find the accounts and the qos of $USER"
  assocs=$(asked "$(my_assocs account,partition,qos)" </dev/null)
  if [ ${#keep[@]} -gt 0 ]; then accounts=$(IFS=,; printf '%s' "${keep[*]}"); else accounts=$(cut -d'|' -f1 <<<"$assocs" | sed '/^$/d' | sort -u | paste -sd,); fi
  [ -n "$accounts" ] || return $bad
  heading "find the qos of the partitions"
  parts=$(asked "scontrol -a show partition -o" </dev/null)
  qos=$({ A=",$accounts," awk -F'|' 'index(ENVIRON["A"], "," $1 ",") { gsub(/,/, "\n", $3); print $3 }' <<<"$assocs"
    sed -n 's/.* QoS=\([^ ]*\).*/\1/p' <<<"$parts"; } | awk 'NF && $0 != "N/A" && !seen[$0]++' | paste -sd,)
  group=$(id -gn)
  line="{ echo groups; id -Gn; echo assocs; $(my_assocs account,partition,qos); echo partitions; scontrol -a show partition -o"
  line+="; echo limits; $(quoted scontrol show assoc_mgr "accounts=$accounts" flags=assoc) || echo failed"
  [ -z "$qos" ] || line+="; echo qos; $(quoted scontrol show assoc_mgr flags=qos "qos=$qos") || echo failed"
  for fs in $(conf allocation.quota); do line+="; $(writes "lfs $fs:$group"$'\n'); $(quoted lfs quota -q -g "$group" "$fs") || echo failed"; done
  vars=("accounts=$accounts")
  [ -z "${OPT[users]-}" ] || vars+=(users=1)
  [ "${CONF[allocation.tres]}" = "${DEF[allocation.tres]}" ] || vars+=("tres=${CONF[allocation.tres]:-off}")
  heading "list the limits and their use"
  listed allocation "$line; echo config; scontrol show config || echo failed; } | $(program allocation "${vars[@]}")" || rc=$?
  return $((rc ? rc : bad))
}
