# allocation.awk: the records of list allocation. A line with the name of an answer stands before it, and "failed" where it has none:
# groups (id -Gn), assocs (ACCOUNT|PARTITION|QOS of the user), partitions (scontrol show partition -o), limits and qos (scontrol show
# assoc_mgr of the accounts and of the QOS), "lfs FILESYSTEM:GROUP" (lfs quota) and config (scontrol show config). accounts holds the
# accounts to list, separated by commas; with users set the association of each user is listed; tres holds the TRES to list.

BEGIN {
    OFS = "\t"; me = ENVIRON["USER"]; all = users
    if (tres == "") tres = "cpu,gres/gpu,mem"
    if (tres == "off") tres = ""
}

/^(groups|assocs|partitions|limits|qos|config)$/ || /^lfs / {
    from = $1; qid = id = ""; got = 0
    if (from == "lfs") { quota = substr($0, 5); fs = quota; sub(/:[^:]*$/, "", fs) }
    next
}
$0 == "failed" {
    print "slurmctl: " (from == "lfs" ? "lfs quota failed on " fs : "scontrol failed; " (from == "limits" ? "association limits are" : \
        from == "qos" ? "QOS limits are" : "MaxArraySize is") " missing") > "/dev/stderr"
    next
}

from == "groups" { groups = "," $0 ","; gsub(/ /, ",", groups); next }

from == "assocs" { split($0, f, "|"); if (on(accounts, f[1])) { na++; acct[na] = f[1]; apart[na] = f[2]; aqos[na] = f[3] } next }

from == "partitions" {
    delete v; for (i = 1; i <= NF; i++) { k = $i; sub(/=.*/, "", k); v[k] = substr($i, length(k) + 2) }
    np++; pn[np] = v["PartitionName"]; pa[np] = v["AllowAccounts"]; pd[np] = v["DenyAccounts"]; pqa[np] = v["AllowQos"]; pqd[np] = v["DenyQos"]
    pq[np] = v["QoS"]; pg[np] = v["AllowGroups"]; next
}

from == "limits" && /^ClusterName=/ {
    a = $0; sub(/.* Account=/, "", a); sub(/ .*/, "", a); u = $0; sub(/.* UserName=/, "", u); sub(/[( ].*/, "", u)
    id = (u == "" ? a : all || u "" == me "" ? a "/" u : ""); next
}
from == "limits" && id != "" { limits(id, $0); next }

from == "qos" && /^QOS=/ { q = $0; sub(/^QOS=/, "", q); sub(/\(.*/, "", q); qid = "qos:" q; mode = ""; next }
from == "qos" && /^ +Account Limits/ { mode = "a"; next }
from == "qos" && /^ +User Limits/ { mode = "u"; next }
from == "qos" && !/=/ && mode != "" {
    e = $0; gsub(/^ +| +$/, "", e); sub(/\(.*/, "", e)
    keep = (mode == "a" ? on(accounts, e) : (all || e "" == me "")); next
}
from == "qos" && qid != "" { if (mode == "") limits(qid, $0); else if (keep) limits(qid "/" e, $0); next }

# lfs puts a long name of a filesystem on a line of its own, its numbers on the next: kbytes used, quota, limit, grace, files used,
# quota, limit, grace; 0 is no limit
from == "lfs" && $1 "" == fs "" && !got++ {
    s = $0; sub(/^ *[^ ]+ */, "", s); if (split(s, t, " ") < 8 && (getline l) > 0) s = s " " l
    n = split(s, t, " "); for (i = 1; i <= n; i++) sub(/\*$/, "", t[i])
    b = sprintf("%.0f", t[1] * 1024)
    row(quota, "quota", "bytes", b, (t[2] > 0 ? sprintf("%.0f", t[2] * 1024) : "-"))
    row(quota, "limit", "bytes", b, (t[3] > 0 ? sprintf("%.0f", t[3] * 1024) : "-"))
    row(quota, "quota", "files", t[5], (t[6] > 0 ? t[6] : "-"))
    row(quota, "limit", "files", t[5], (t[7] > 0 ? t[7] : "-"))
    next
}

from == "config" && $1 == "ClusterName" { cluster = $3 }
from == "config" && $1 == "MaxArraySize" { most = $3 }

END {
    if (most != "") row(cluster, "MaxArraySize", "tasks", "-", most)
    # one submit row for each account, partition and QOS the user may submit to
    for (i = 1; i <= na; i++) {
        m = split(aqos[i], qs, ",")
        for (j = 1; j <= m; j++) for (p = 1; p <= np; p++)
            if ((apart[i] == "" || apart[i] "" == pn[p] "") && allowed(pa[p], pd[p], acct[i]) && allowed(pqa[p], pqd[p], qs[j]) && member(pg[p]) && !seen[acct[i], pn[p], qs[j]]++)
                slots(acct[i] "/" pn[p] "/" qs[j], acct[i], qs[j], pq[p])
    }
}

function num(x) { return x ~ /^-?[0-9]+(\.[0-9]+)?$/ }
function row(id, k, t, u, g,    f) {
    f = "-"; if (num(u) && num(g)) { f = g - u; f = (f == int(f) ? sprintf("%.0f", f) : sprintf("%.2f", f)) }
    print id, k, t, u, g, f
    if (t == "jobs") { used[id, k] = u; lim[id, k] = g }
}

# limits(ID, S): a row for each limit NAME=GRANTED(USED) of S, for one of TRES for each of those in tres
function limits(id, s,    n, i, t, k, v, m, j, kv, name, g, u) {
    n = split(s, t, " ")
    for (i = 1; i <= n; i++) {
        k = t[i]; v = substr(k, index(k, "=") + 1); k = substr(k, 1, index(k, "=") - 1)
        if (k !~ /^(Grp|Max)[A-Za-z]+$/ || v !~ /\(/) continue
        if (index(v, "=")) {
            m = split(v, kv, ",")
            for (j = 1; j <= m; j++) {
                name = substr(kv[j], 1, index(kv[j], "=") - 1); if (!on(tres, name)) continue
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
function member(list,    m, i, e) { if (list == "" || list == "ALL") return 1; m = split(list, e, ","); for (i = 1; i <= m; i++) if (index(groups, "," e[i] ",")) return 1; return 0 }

# slots(ID, A, Q, PQ): the tightest of the submit limits of the association, the QOS and the partition QOS: its use, limit and what is free
function slots(id, a, q, pq,    c, cand, m, i, k, best, bf) {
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
