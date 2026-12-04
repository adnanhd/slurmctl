# cluster.sh: nodes, partitions, QOS, accounts and the limits of accounts.

cmd_list_nodes() {
  parse_args "list nodes" "$@"
  local -a part=()
  [ -z "${OPT[partition]-}" ] || part=(-p "${OPT[partition]}")
  {
    scontrol show node -o | sed 's/^/S\t/' || say "scontrol failed; resources are missing"
    sinfo -N -h -o '%N|%P|%T|%E' ${part[@]+"${part[@]}"} | sed 's/^/I\t/'
  } | awk -F'\t' -v OFS='\t' -v free=",$(conf nodes.free_states)," -v states="${OPT[state]-}" -v nodes="${ARGS[*]-}" '
    function tres(s, key,   n, i, kv) { n = split(s, kv, ","); for (i = 1; i <= n; i++) if (index(kv[i], key "=") == 1) return substr(kv[i], length(key) + 2); return 0 }
    function dash(s) { return s == "" ? "-" : s }
    BEGIN { ns = split(states, want, ","); nn = split(nodes, w, " "); for (i = 1; i <= nn; i++) only[w[i]] = 1 }
    $1 == "S" {
      n = split($2, t, " "); key = ""
      for (i = 1; i <= n; i++)
        if (match(t[i], /^[A-Za-z][A-Za-z0-9_\/:]*=/)) { key = substr(t[i], 1, RLENGTH - 1); v[key] = substr(t[i], RLENGTH + 1) }
        else if (key != "") v[key] = v[key] " " t[i]
      node = v["NodeName"]; cpus[node] = v["CPUTot"]; calloc[node] = v["CPUAlloc"]; mem[node] = v["RealMemory"]
      malloc[node] = v["AllocMem"]; gpus[node] = tres(v["CfgTRES"], "gres/gpu"); galloc[node] = tres(v["AllocTRES"], "gres/gpu")
      delete v; next
    }
    {
      s = $2; node = s; sub(/\|.*/, "", node); s = substr(s, length(node) + 2)
      part = s; sub(/\|.*/, "", part); s = substr(s, length(part) + 2); sub(/\*$/, "", part)
      state = s; sub(/\|.*/, "", state); why = substr(s, length(state) + 2)
      if (nn && !(node in only)) next
      if (ns) { ok = 0; for (i = 1; i <= ns; i++) if (index(state, want[i]) == 1) ok = 1; if (!ok) next }
      if (!(node in st)) order[++no] = node
      st[node] = state; reason[node] = (why == "none" || why == "" ? "-" : why)
      parts[node] = parts[node] (parts[node] == "" ? "" : ",") part
    }
    END {
      for (i = 1; i <= no; i++) {
        n = order[i]; f = index(free, "," st[n] ",") > 0
        print n, parts[n], st[n], (n in cpus ? (f ? cpus[n] - calloc[n] : 0) : "-"), dash(cpus[n]),
          (n in cpus ? (f ? gpus[n] - galloc[n] : 0) : "-"), dash(gpus[n]),
          (n in cpus ? (f ? mem[n] - malloc[n] : 0) : "-"), dash(mem[n]), reason[n]
      }
    }' | sort -t "$TAB" -k1,1V | output NODE PARTITION STATE CPUS_FREE CPUS GPUS_FREE GPUS MEM_FREE_MB MEM_MB REASON
}

cmd_list_partitions() {
  parse_args "list partitions" "$@"
  sinfo -h -s -o '%R|%a|%l|%F|%C' | tr '|' '\t' | sort -t "$TAB" -k1,1 |
    output PARTITION AVAIL TIMELIMIT NODES_A/I/O/T CPUS_A/I/O/T
}

# my_assocs FIELD...: the fields of the user's associations, one line each, joined by |
my_assocs() { sacctmgr -n -P show assoc user="$USER" format="$(IFS=,; printf '%s' "$*")"; }

cmd_list_qos() {
  parse_args "list qos" "$@"
  local names
  names=$(my_assocs qos | tr ',' '\n' | grep . | sort -u | paste -sd,)
  [ -n "$names" ] || return 0
  sacctmgr -n -P show qos "$names" format=Name,Priority,MaxWall,MaxTRESPU,MaxTRESPA,MaxJobsPU,MaxSubmitPU,GrpTRES |
    awk -F'|' -v OFS='\t' '{ for (i = 1; i <= NF; i++) if ($i == "") $i = "-"; print }' | sort -t "$TAB" -k1,1 |
    output QOS PRIORITY MAXWALL MAXTRESPU MAXTRESPA MAXJOBSPU MAXSUBMITPU GRPTRES
}

cmd_list_accounts() {
  parse_args "list accounts" "$@"
  my_assocs account cluster | awk -F'|' -v OFS='\t' '!seen[$0]++ { print $1, $2 }' | sort | output ACCOUNT CLUSTER
}
