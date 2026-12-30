# nodes.awk: the records of list nodes. The input is what scontrol -d show node -o prints, or "scontrol failed", and NODE|PARTITION|
# STATE|REASON for each node and partition from sinfo. nodes holds the nodes to list, separated by blanks, and state the states, by
# their start, separated by commas; else every node is listed. free holds the states in which the resources of a node are free.

BEGIN {
    OFS = "\t"
    if (free == "") free = "idle,mixed,completing,planned"
    ns = split(state, want, ","); nn = split(nodes, w, " ")
    for (i = 1; i <= nn; i++) only[w[i]] = 1
}

$0 == "scontrol failed" { say("scontrol failed; resources are missing"); next }

/^NodeName=/ {
    n = split($0, t, " "); key = ""
    for (i = 1; i <= n; i++)
        if (match(t[i], /^[A-Za-z][A-Za-z0-9_\/:]*=/)) { key = substr(t[i], 1, RLENGTH - 1); v[key] = substr(t[i], RLENGTH + 1) }
        else if (key != "") v[key] = v[key] " " t[i]
    node = v["NodeName"]; cpus[node] = v["CPUTot"]; calloc[node] = v["CPUAlloc"]; mem[node] = v["RealMemory"]
    kinds[node] = types(v["Gres"], v["GresUsed"]); feats[node] = v["AvailableFeatures"]
    malloc[node] = v["AllocMem"]; gpus[node] = tres(v["CfgTRES"], "gres/gpu") + 0; galloc[node] = tres(v["AllocTRES"], "gres/gpu") + 0
    delete v; next
}

/\|/ {
    s = $0; node = s; sub(/\|.*/, "", node); s = substr(s, length(node) + 2)
    part = s; sub(/\|.*/, "", part); s = substr(s, length(part) + 2); sub(/\*$/, "", part)
    st_ = s; sub(/\|.*/, "", st_); why = substr(s, length(st_) + 2)
    if (nn && !(node in only)) next
    if (ns) { ok = 0; for (i = 1; i <= ns; i++) if (index(st_, want[i]) == 1) ok = 1; if (!ok) next }
    if (!(node in st)) order[++no] = node
    st[node] = st_; reason[node] = (why == "none" || why == "" ? "-" : why)
    parts[node] = parts[node] (parts[node] == "" ? "" : ",") part
}

END {
    for (i = 1; i <= no; i++) {
        n = order[i]; f = index("," free ",", "," st[n] ",") > 0
        print n, parts[n], st[n], (n in cpus ? (f ? cpus[n] - calloc[n] : 0) : "-"), dash(cpus[n]),
            (n in cpus ? (f ? gpus[n] - galloc[n] : 0) : "-"), dash(gpus[n]),
            (n in cpus ? (f ? mem[n] - malloc[n] : 0) : "-"), dash(mem[n]), reason[n], dash(kinds[n]), dash(feats[n])
    }
}

function dash(s) { return s ~ /^(|\(null\))$/ ? "-" : s }

# types(ALL, USED): TYPE:USED/ALL of each GPU type of a Gres value, in its order; a GPU without a type is a gpu
function types(all, used,    n, i, m, g, p, t, u, out) {
    gsub(/\([^)]*\)/, "", all); gsub(/\([^)]*\)/, "", used)
    n = split(used, g, ","); for (i = 1; i <= n; i++) { m = split(g[i], p, ":"); if (p[1] == "gpu") u[m > 2 ? p[2] : "gpu"] = p[m] }
    n = split(all, g, ",")
    for (i = 1; i <= n; i++) { m = split(g[i], p, ":"); if (p[1] == "gpu") { t = (m > 2 ? p[2] : "gpu"); out = out (out == "" ? "" : ",") t ":" u[t] + 0 "/" p[m] } }
    return out
}
