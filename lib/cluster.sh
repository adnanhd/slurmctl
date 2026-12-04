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

cmd_list_allocation() {
  parse_args "list allocation" "$@"
  local accounts qos fs group
  local -a who=("users=$USER")
  [ -z "${OPT[users]-}" ] || who=()
  if [ ${#ARGS[@]} -gt 0 ]; then accounts=$(IFS=,; printf '%s' "${ARGS[*]}")
  else accounts=$(my_assocs account | sort -u | paste -sd,); fi
  [ -n "$accounts" ] || return 0
  qos=$(my_assocs account qos | awk -F'|' -v a=",$accounts," 'index(a, "," $1 ",") { print $2 }' | tr ',' '\n' | grep . | sort -u | paste -sd,)
  group=$(id -gn)
  {
    scontrol show assoc_mgr "accounts=$accounts" ${who[@]+"${who[@]}"} flags=assoc | sed 's/^/S\t/' || say "scontrol failed; association limits are missing"
    [ -z "$qos" ] || scontrol show assoc_mgr flags=qos "qos=$qos" | sed 's/^/Q\t/' || say "scontrol failed; QOS limits are missing"
    for fs in $(conf allocation.quota); do
      # lfs puts a long filesystem name on a line of its own, its numbers on the next
      lfs quota -q -g "$group" "$fs" | awk -v OFS='\t' -v fs="$fs" -v id="$fs:$group" '
        $1 == fs { s = $0; sub(/^ *[^ ]+ */, "", s); if (split(s, t, " ") < 8 && (getline l) > 0) s = s " " l; print "F", id, s; exit }' ||
        say "lfs quota failed on $fs"
    done
  } | awk -F'\t' -v OFS='\t' -v tres=",$(conf allocation.tres)," -v accounts=",$accounts," -v me="$USER" -v all="${OPT[users]-}" '
    function limits(id, s,   n, i, t, k, v, m, j, kv, name, lim, used) {
      n = split(s, t, " ")
      for (i = 1; i <= n; i++) {
        k = t[i]; v = substr(k, index(k, "=") + 1); k = substr(k, 1, index(k, "=") - 1)
        if (k !~ /^(Grp|Max)[A-Za-z]+$/ || v !~ /\(/) continue
        if (index(v, "=")) {
          m = split(v, kv, ",")
          for (j = 1; j <= m; j++) {
            name = substr(kv[j], 1, index(kv[j], "=") - 1); if (index(tres, "," name ",") == 0) continue
            lim = substr(kv[j], index(kv[j], "=") + 1); used = lim; sub(/^[^(]*\(/, "", used); sub(/\).*/, "", used); sub(/\(.*/, "", lim)
            print id, k, name, used, (lim == "N" ? "-" : lim)
          }
        } else {
          used = v; sub(/^[^(]*\(/, "", used); sub(/\).*/, "", used); lim = v; sub(/\(.*/, "", lim)
          print id, k, (k ~ /Wall/ ? "wall" : "jobs"), used, (lim == "N" ? "-" : lim)
        }
      }
    }
    $1 == "S" && $2 ~ /^ClusterName=/ {
      a = $2; sub(/.* Account=/, "", a); sub(/ .*/, "", a); u = $2; sub(/.* UserName=/, "", u); sub(/[( ].*/, "", u)
      id = (u == "" ? a : a "/" u); next
    }
    $1 == "S" && id != "" { limits(id, $2); next }
    $1 == "Q" && $2 ~ /^QOS=/ { q = $2; sub(/^QOS=/, "", q); sub(/\(.*/, "", q); qid = "qos:" q; mode = ""; next }
    $1 == "Q" && $2 ~ /^ +Account Limits/ { mode = "a"; next }
    $1 == "Q" && $2 ~ /^ +User Limits/ { mode = "u"; next }
    $1 == "Q" && $2 !~ /=/ && mode != "" { e = $2; gsub(/^ +| +$/, "", e); sub(/\(.*/, "", e)
      keep = (mode == "a" ? index(accounts, "," e ",") > 0 : (all || e == me)); next }
    $1 == "Q" && qid != "" { if (mode == "") limits(qid, $2); else if (keep) limits(qid "/" e, $2); next }
    $1 == "F" {
      # kbytes used, quota, limit, grace, files used, quota, limit, grace; 0 is no limit
      n = split($3, t, " "); for (i = 1; i <= n; i++) sub(/\*$/, "", t[i])
      b = sprintf("%.0f", t[1] * 1024)
      print $2, "quota", "bytes", b, (t[2] > 0 ? sprintf("%.0f", t[2] * 1024) : "-")
      print $2, "limit", "bytes", b, (t[3] > 0 ? sprintf("%.0f", t[3] * 1024) : "-")
      print $2, "quota", "files", t[5], (t[6] > 0 ? t[6] : "-")
      print $2, "limit", "files", t[5], (t[7] > 0 ? t[7] : "-")
    }' | output ID LIMIT TRES USED GRANTED
}
