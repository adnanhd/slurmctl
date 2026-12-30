# jobs.awk: the records of list jobs, list tasks and watch, named by list. The input is the answer of squeue, a line sacct, and the
# answer of sacct; "squeue failed" or "sacct failed" stands where there is none. ids holds the jobs to list, else root the project
# whose jobs they are, by their comment or their working folder; else each job is listed. state holds the states to keep, separated
# by commas, each also by its start; active and failed hold those that count as such.

BEGIN {
    OFS = "\t"
    if (active == "") active = "PENDING,RUNNING,CONFIGURING,COMPLETING,SUSPENDED,REQUEUED,RESIZING"
    if (failed == "") failed = "FAILED,TIMEOUT,OUT_OF_MEMORY,NODE_FAIL,BOOT_FAIL,DEADLINE"
    gsub(/,/, "|", active); active = "^(" active ")"
    gsub(/,/, "|", failed); failed = "^(" failed ")"
    ns = split(state, keep, ",")
    n = split(ids, a, " ")
    for (i = 1; i <= n; i++) { split(a[i], p, "_"); want[p[1]] = 1; if (2 in p) wtask[p[1] SUBSEP p[2]] = 1; else wjob[p[1]] = 1 }
}

$0 == "sacct" { put(); acct = 1; next }
$0 == "squeue failed" { put(); say("squeue failed; queued jobs are missing"); next }
$0 == "sacct failed" { put(); say("sacct failed; ended jobs are missing"); next }
starts($0) { put(); r = $0; next }
r != "" { r = r "\037" $0 }

END {
    put()
    for (i = 1; i <= nk; i++) {
        if (list != "jobs") {
            if (n && !(J[i] in wjob) && !((J[i] SUBSEP T[i]) in wtask)) continue
            put_row((T[i] == "-" ? J[i] : J[i] "_" T[i]), S[i], ST[i] OFS E[i] OFS ND[i] OFS R[i] OFS X[i] OFS EN[i] OFS dash(esc(N[i])) OFS C[i] OFS Q[i] OFS L[i])
            continue
        }
        j = J[i]; c[j]++; if (T[i] != "-") arr[j] = 1
        if (S[i] == "COMPLETED") done_[j]++
        else if (S[i] == "RUNNING") { run[j]++; if (ND[i] != "-" && !((j SUBSEP ND[i]) in hn)) { hn[j SUBSEP ND[i]] = 1; nodes[j] = nodes[j] (nodes[j] == "" ? "" : ",") ND[i] } }
        else if (S[i] ~ active) { pend[j]++; if (!(j in pst)) { pst[j] = S[i]; why[j] = R[i] } }
        else if (S[i] ~ failed) { fail[j]++; if (!(j in fst)) fst[j] = S[i] }
        else if (!(j in ost)) ost[j] = S[i]
        if (ST[i] != "-" && (!(j in start) || ST[i] < start[j])) start[j] = ST[i]
        if (SU[i] != "-" && (!(j in subm) || SU[i] < subm[j])) subm[j] = SU[i]
        if (!(j in el) || secs(E[i]) > secs(el[j])) el[j] = E[i]
    }
    for (o = 1; o <= nj && list == "jobs"; o++) {
        j = order[o]; f = first[j]; k = cget(cm[j], "commit")
        s = run[j] ? "RUNNING" : pend[j] ? pst[j] : fail[j] ? fst[j] : (j in ost) ? ost[j] : "COMPLETED"
        put_row(j, s, (arr[j] ? done_[j] + 0 "/" run[j] + 0 "/" pend[j] + 0 "/" fail[j] + 0 "/" c[j] : "-") OFS dash(esc(N[f])) OFS P[f] OFS \
            (j in subm ? subm[j] : "-") OFS (j in start ? start[j] : "-") OFS el[j] OFS (j in nodes ? nodes[j] : "-") OFS \
            (pend[j] && !run[j] ? why[j] : "-") OFS (k == "" ? "-" : substr(k, 1, 10)) OFS dash(esc(cmd[j])) OFS (cm[j] == "" ? "-" : esc(cm[j])))
    }
    exit absent(list == "watch" ? list : "list " list, ids)
}

# put_row(ID, STATE, REST): the row of ID, unless state leaves its state out
function put_row(id, st, rest,    i) {
    has(id)
    for (i = 1; i <= ns; i++) if (index(st, keep[i]) == 1) break
    if (i <= ns || !ns) print id, st, rest
}

# put(): the record in r: the 13 fields that squeue and sacct give alike, for sacct the CPUs asked for, the exit status and the end,
# and for both the comment and the submit line or command
function put(    f, id, i, m, parts, b, x, job, tk, line, jc) {
    if (r == "") return
    cut(r, acct ? 18 : 15, f); r = ""
    split(f[1], id, "_"); job = id[1]; tk = id[2]; if (tk == "" || tk == "N/A") tk = "-"
    KNOWN[job] = 1
    line = f[acct ? 18 : 15]; gsub(/\037/, "\n", line)
    jc = job_comment(f[acct ? 17 : 14], line)
    if (n) { if (!(job in want)) return }
    else if (root != "" && !mine(jc, f[10], root)) return
    if (jc != "" && (!(job in cm) || cm[job] == "")) cm[job] = jc
    st = f[2]; sub(/ .*/, "", st)
    if (acct && line != "") cmd[job] = line; else if (!(job in cmd)) cmd[job] = line
    if (tk !~ /^\[/) { row(job, tk, f); return }
    tk = substr(tk, 2, length(tk) - 2); sub(/%.*/, "", tk); m = split(tk, parts, ",")
    for (i = 1; i <= m; i++) if (split(parts[i], b, "-") == 2) { for (x = b[1]; x <= b[2]; x++) row(job, x, f) } else row(job, parts[i], f)
}
function row(job, tk, f,    k) {
    k = job SUBSEP tk
    if (k in seen) return
    seen[k] = 1; J[++nk] = job; T[nk] = tk; S[nk] = st; P[nk] = f[3]; N[nk] = f[4]; SU[nk] = when(f[5])
    ST[nk] = when(f[6]); E[nk] = f[7]; ND[nk] = dash(f[8]); R[nk] = dash(f[9]); X[nk] = (acct ? dash(f[15]) : "-"); EN[nk] = (acct ? when(f[16]) : "-")
    C[nk] = dash(acct && f[11] + 0 == 0 ? f[14] : f[11]); Q[nk] = dash(f[12]); L[nk] = limit(f[13])
    if (!(job in first)) { first[job] = nk; order[++nj] = job }
}

function when(s) { if (s ~ /^(|N\/A|Unknown|None|\(null\))$/) return "-"; sub(/T/, " ", s); return substr(s, 1, 16) }
function dash(s) { return s ~ /^(|None|None assigned|\(null\))$/ ? "-" : s }

# limit(S): a time limit as sacct writes it, DAYS-HH:MM:SS; squeue leaves out leading zeros
function limit(s,    d, n, p) {
    if (s !~ /^([0-9]+-)?[0-9]+:[0-9]+(:[0-9]+)?$/) return dash(s)
    d = ""; if ((n = index(s, "-")) > 0) { d = substr(s, 1, n); s = substr(s, n + 1) }
    n = split(s, p, ":"); return d sprintf("%02d:%02d:%02d", (n > 2 ? p[1] : 0), p[n - 1], p[n])
}
