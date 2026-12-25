# cluster.sh: nodes, partitions, QOS, accounts and the limits of accounts.

cmd_list_nodes() {
  parse_args "list nodes" "$@"
  local -a part=(-a) keep=()
  local s a rc=0 st=${OPT[state]-}
  # only a list of every node is kept for completion and for the checks of node names
  [ -z "${OPT[partition]-}${OPT[state]-}" ] && [ ${#ARGS[@]} -eq 0 ] || CACHED=
  [ -z "${OPT[partition]-}" ] || { check_values "list nodes" partitions "${OPT[partition]}"; part=(-p "${OPT[partition]}"); }
  for s in ${st//,/ }; do
    conf_list nodes.states | STATE=${s,,} awk 'index($0, ENVIRON["STATE"]) == 1 { f = 1 } END { exit !f }' ||
      usage_error "list nodes: no state $s$(conf_list nodes.states | nearest "$s")"
  done
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    if known nodes "$a"; then keep+=("$a"); else say "list nodes: no node $a$(cached nodes | nearest "$a")"; rc=1; fi
  done
  [ ${#ARGS[@]} -eq 0 ] || [ ${#keep[@]} -gt 0 ] || return 1
  ARGS=(${keep[@]+"${keep[@]}"})
  {
    wrap scontrol -a -d show node -o | sed 's/^/S\t/' || say "scontrol failed; resources are missing"
    # sinfo takes -a, for the hidden partitions too, or -p, not both
    wrap sinfo "${part[@]}" -N -h -o '%N|%P|%T|%E' | sed 's/^/I\t/'
  } | FREE=",$(conf nodes.free_states)," STATES=${OPT[state]-} NODES=${ARGS[*]-} awk -F'\t' -v OFS='\t' '
    function tres(s, key,   n, i, kv) { n = split(s, kv, ","); for (i = 1; i <= n; i++) if (index(kv[i], key "=") == 1) return substr(kv[i], length(key) + 2); return 0 }
    function dash(s) { return s ~ /^(|\(null\))$/ ? "-" : s }
    # TYPE:USED/ALL of each GPU type of a Gres value, in its order; a GPU without a type is a gpu
    function types(all, used,   n, i, m, g, p, t, u, out) {
      gsub(/\([^)]*\)/, "", all); gsub(/\([^)]*\)/, "", used)
      n = split(used, g, ","); for (i = 1; i <= n; i++) { m = split(g[i], p, ":"); if (p[1] == "gpu") u[m > 2 ? p[2] : "gpu"] = p[m] }
      n = split(all, g, ",")
      for (i = 1; i <= n; i++) { m = split(g[i], p, ":"); if (p[1] == "gpu") { t = (m > 2 ? p[2] : "gpu"); out = out (out == "" ? "" : ",") t ":" u[t] + 0 "/" p[m] } }
      return out
    }
    BEGIN { free = ENVIRON["FREE"]; ns = split(ENVIRON["STATES"], want, ","); nn = split(ENVIRON["NODES"], w, " ")
            for (i = 1; i <= nn; i++) only[w[i]] = 1 }
    $1 == "S" {
      n = split($2, t, " "); key = ""
      for (i = 1; i <= n; i++)
        if (match(t[i], /^[A-Za-z][A-Za-z0-9_\/:]*=/)) { key = substr(t[i], 1, RLENGTH - 1); v[key] = substr(t[i], RLENGTH + 1) }
        else if (key != "") v[key] = v[key] " " t[i]
      node = v["NodeName"]; cpus[node] = v["CPUTot"]; calloc[node] = v["CPUAlloc"]; mem[node] = v["RealMemory"]
      kinds[node] = types(v["Gres"], v["GresUsed"]); feats[node] = v["AvailableFeatures"]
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
          (n in cpus ? (f ? mem[n] - malloc[n] : 0) : "-"), dash(mem[n]), reason[n], dash(kinds[n]), dash(feats[n])
      }
    }' | sort -t "$TAB" -k1,1V | output NODE PARTITION STATE CPUS_FREE CPUS GPUS_FREE GPUS MEM_FREE_MB MEM_MB REASON GPU_TYPES FEATURES
  return $rc
}

cmd_list_partitions() {
  parse_args "list partitions" "$@"
  wrap sinfo -a -h -s -o '%R|%a|%l|%F|%C' | tr '|' '\t' | sort -t "$TAB" -k1,1 |
    output PARTITION AVAIL TIMELIMIT NODES_A/I/O/T CPUS_A/I/O/T
}

# my_assocs FIELD...: the fields of the user's associations, one line each, joined by |
my_assocs() { wrap sacctmgr -n -P show assoc user="$USER" format="$(IFS=,; printf '%s' "$*")"; }

cmd_list_qos() {
  parse_args "list qos" "$@"
  local names
  names=$(my_assocs qos | tr ',' '\n' | grep . | sort -u | paste -sd,)
  [ -n "$names" ] || return 0
  wrap sacctmgr -n -P show qos "$names" format=Name,Priority,MaxWall,MaxTRESPU,MaxTRESPA,MaxJobsPU,MaxSubmitPU,GrpTRES |
    awk -F'|' -v OFS='\t' '{ for (i = 1; i <= NF; i++) if ($i == "") $i = "-"; print }' | sort -t "$TAB" -k1,1 |
    output QOS PRIORITY MAXWALL MAXTRESPU MAXTRESPA MAXJOBSPU MAXSUBMITPU GRPTRES
}

cmd_list_accounts() {
  parse_args "list accounts" "$@"
  my_assocs account cluster | awk -F'|' -v OFS='\t' '!seen[$0]++ { print $1, $2 }' | sort | output ACCOUNT CLUSTER
}

cmd_list_allocation() {
  parse_args "list allocation" "$@"
  local accounts assocs parts qos fs group a rc=0
  local -a keep=()
  for a in ${ARGS[@]+"${ARGS[@]}"}; do
    if known accounts "$a"; then keep+=("$a"); else say "list allocation: no account $a$(cached accounts | nearest "$a")"; rc=1; fi
  done
  [ ${#ARGS[@]} -eq 0 ] || [ ${#keep[@]} -gt 0 ] || return 1
  if [ ${#keep[@]} -gt 0 ]; then accounts=$(IFS=,; printf '%s' "${keep[*]}")
  else accounts=$(my_assocs account | sort -u | paste -sd,); fi
  [ -n "$accounts" ] || return $rc
  # ACCOUNT PARTITION QOS of each association of the user, and NAME ALLOWACCOUNTS DENYACCOUNTS ALLOWQOS DENYQOS QOS
  # ALLOWGROUPS of each partition
  assocs=$(my_assocs account partition qos | ACCOUNTS=",$accounts," awk -F'|' -v OFS='\t' 'index(ENVIRON["ACCOUNTS"], "," $1 ",") { $1 = $1; print }')
  parts=$(wrap scontrol -a show partition -o | awk -v OFS='\t' '{
    delete v; for (i = 1; i <= NF; i++) { k = $i; sub(/=.*/, "", k); v[k] = substr($i, length(k) + 2) }
    print v["PartitionName"], v["AllowAccounts"], v["DenyAccounts"], v["AllowQos"], v["DenyQos"], v["QoS"], v["AllowGroups"] }')
  qos=$({ cut -f3 <<<"$assocs" | tr ',' '\n'; cut -f6 <<<"$parts"; } | awk 'NF && $0 != "N/A" && !seen[$0]++' | paste -sd,)
  group=$(id -gn)
  {
    wrap scontrol show assoc_mgr "accounts=$accounts" flags=assoc | sed 's/^/S\t/' || say "scontrol failed; association limits are missing"
    [ -z "$qos" ] || wrap scontrol show assoc_mgr flags=qos "qos=$qos" | sed 's/^/Q\t/' || say "scontrol failed; QOS limits are missing"
    for fs in $(conf allocation.quota); do
      # lfs puts a long filesystem name on a line of its own, its numbers on the next
      wrap lfs quota -q -g "$group" "$fs" | QUOTA_FS=$fs QUOTA_ID=$fs:$group awk -v OFS='\t' '
        $1 "" == ENVIRON["QUOTA_FS"] "" && !n++ {
          s = $0; sub(/^ *[^ ]+ */, "", s); if (split(s, t, " ") < 8 && (getline l) > 0) s = s " " l; print "F", ENVIRON["QUOTA_ID"], s
        }' ||
        say "lfs quota failed on $fs"
    done
    [ -z "$assocs" ] || sed 's/^/A\t/' <<<"$assocs"
    [ -z "$parts" ] || sed 's/^/P\t/' <<<"$parts"
    wrap scontrol show config | awk -v OFS='\t' '$1 == "ClusterName" { c = $3 } $1 == "MaxArraySize" { m = $3 } END { if (m != "") print "C", c, m }' ||
      say "scontrol failed; MaxArraySize is missing"
  } | TRES=",$(conf allocation.tres)," ACCOUNTS=",$accounts," ME=$USER MY_GROUPS=",$(id -Gn | tr ' ' ',')," \
      awk -F'\t' -v OFS='\t' -v all="${OPT[users]-}" '
    BEGIN { tres = ENVIRON["TRES"]; accounts = ENVIRON["ACCOUNTS"]; me = ENVIRON["ME"]; groups = ENVIRON["MY_GROUPS"] }
    function num(x) { return x ~ /^-?[0-9]+(\.[0-9]+)?$/ }
    function row(id, k, t, u, g,   f) {
      f = "-"; if (num(u) && num(g)) { f = g - u; f = (f == int(f) ? sprintf("%.0f", f) : sprintf("%.2f", f)) }
      print id, k, t, u, g, f
      if (t == "jobs") { used[id, k] = u; lim[id, k] = g }
    }
    function limits(id, s,   n, i, t, k, v, m, j, kv, name, g, u) {
      n = split(s, t, " ")
      for (i = 1; i <= n; i++) {
        k = t[i]; v = substr(k, index(k, "=") + 1); k = substr(k, 1, index(k, "=") - 1)
        if (k !~ /^(Grp|Max)[A-Za-z]+$/ || v !~ /\(/) continue
        if (index(v, "=")) {
          m = split(v, kv, ",")
          for (j = 1; j <= m; j++) {
            name = substr(kv[j], 1, index(kv[j], "=") - 1); if (index(tres, "," name ",") == 0) continue
            g = substr(kv[j], index(kv[j], "=") + 1); u = g; sub(/^[^(]*\(/, "", u); sub(/\).*/, "", u); sub(/\(.*/, "", g)
            row(id, k, name, u, (g == "N" ? "-" : g))
          }
        } else {
          u = v; sub(/^[^(]*\(/, "", u); sub(/\).*/, "", u); g = v; sub(/\(.*/, "", g)
          row(id, k, (k ~ /Wall/ ? "wall" : "jobs"), u, (g == "N" ? "-" : g))
        }
      }
    }
    function on(list, x) { return index("," list ",", "," x ",") > 0 }
    function allowed(allow, deny, x) { return (allow == "" || allow == "ALL" || on(allow, x)) && !on(deny, x) }
    function member(list,   m, i, e) { if (list == "" || list == "ALL") return 1; m = split(list, e, ","); for (i = 1; i <= m; i++) if (index(groups, "," e[i] ",")) return 1; return 0 }
    # the tightest of the submit limits of the association, the QOS and the partition QOS: its use, limit and free count
    function slots(id, a, q, pq,   c, cand, m, i, k, best, bf) {
      c = a SUBSEP "GrpSubmitJobs|" a "/" me SUBSEP "GrpSubmitJobs|" a "/" me SUBSEP "MaxSubmitJobs"
      c = c "|qos:" q SUBSEP "GrpSubmitJobs|qos:" q "/" a SUBSEP "MaxSubmitJobsPA|qos:" q "/" me SUBSEP "MaxSubmitJobsPU"
      if (pq != "" && pq != "N/A") c = c "|qos:" pq SUBSEP "GrpSubmitJobs|qos:" pq "/" a SUBSEP "MaxSubmitJobsPA|qos:" pq "/" me SUBSEP "MaxSubmitJobsPU"
      m = split(c, cand, "|"); best = ""
      for (i = 1; i <= m; i++) {
        k = cand[i]
        if ((k in lim) && num(lim[k]) && num(used[k]) && (best == "" || lim[k] - used[k] < bf)) { best = k; bf = lim[k] - used[k] }
      }
      if (best != "") { print id, "submit", "jobs", used[best], lim[best], sprintf("%.0f", bf); return }
      k = "qos:" q "/" me SUBSEP "MaxSubmitJobsPU"
      print id, "submit", "jobs", (k in used ? used[k] : "-"), "-", "-"
    }
    $1 == "S" && $2 ~ /^ClusterName=/ {
      a = $2; sub(/.* Account=/, "", a); sub(/ .*/, "", a); u = $2; sub(/.* UserName=/, "", u); sub(/[( ].*/, "", u)
      id = (u == "" ? a : all || u "" == me "" ? a "/" u : ""); next
    }
    $1 == "S" && id != "" { limits(id, $2); next }
    $1 == "Q" && $2 ~ /^QOS=/ { q = $2; sub(/^QOS=/, "", q); sub(/\(.*/, "", q); qid = "qos:" q; mode = ""; next }
    $1 == "Q" && $2 ~ /^ +Account Limits/ { mode = "a"; next }
    $1 == "Q" && $2 ~ /^ +User Limits/ { mode = "u"; next }
    $1 == "Q" && $2 !~ /=/ && mode != "" { e = $2; gsub(/^ +| +$/, "", e); sub(/\(.*/, "", e)
      keep = (mode == "a" ? index(accounts, "," e ",") > 0 : (all || e "" == me "")); next }
    $1 == "Q" && qid != "" { if (mode == "") limits(qid, $2); else if (keep) limits(qid "/" e, $2); next }
    $1 == "F" {
      # kbytes used, quota, limit, grace, files used, quota, limit, grace; 0 is no limit
      n = split($3, t, " "); for (i = 1; i <= n; i++) sub(/\*$/, "", t[i])
      b = sprintf("%.0f", t[1] * 1024)
      row($2, "quota", "bytes", b, (t[2] > 0 ? sprintf("%.0f", t[2] * 1024) : "-"))
      row($2, "limit", "bytes", b, (t[3] > 0 ? sprintf("%.0f", t[3] * 1024) : "-"))
      row($2, "quota", "files", t[5], (t[6] > 0 ? t[6] : "-"))
      row($2, "limit", "files", t[5], (t[7] > 0 ? t[7] : "-"))
      next
    }
    $1 == "A" { na++; acct[na] = $2; apart[na] = $3; aqos[na] = $4; next }
    $1 == "P" { np++; pn[np] = $2; pa[np] = $3; pd[np] = $4; pqa[np] = $5; pqd[np] = $6; pq[np] = $7; pg[np] = $8; next }
    $1 == "C" { row($2, "MaxArraySize", "tasks", "-", $3); next }
    END {
      # one submit row for each account, partition and QOS the user may submit to
      for (i = 1; i <= na; i++) {
        m = split(aqos[i], qs, ",")
        for (j = 1; j <= m; j++) for (p = 1; p <= np; p++)
          if ((apart[i] == "" || apart[i] "" == pn[p] "") && allowed(pa[p], pd[p], acct[i]) && allowed(pqa[p], pqd[p], qs[j]) && member(pg[p]) && !seen[acct[i], pn[p], qs[j]]++)
            slots(acct[i] "/" pn[p] "/" qs[j], acct[i], qs[j], pq[p])
      }
    }' | output ID LIMIT TRES USED GRANTED FREE
  return $rc
}
