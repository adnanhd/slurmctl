# common.awk: the functions that the programs of the lists and slurmctl itself share. They count bytes, so awk runs with LC_ALL=C.

# esc(S): S as a record field the way tierctl writes one: \\ \t \n \r, and \xNN for each other control byte and each byte that
# is no part of a UTF-8 character
function esc(s,    out, i, n, c, b, m) {
    if (!esc_ord[" "]) for (i = 1; i < 256; i++) esc_ord[sprintf("%c", i)] = i
    n = length(s); out = ""
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1); b = esc_ord[c]
        if (c == "\\") out = out "\\\\"
        else if (c == "\t") out = out "\\t"
        else if (c == "\n") out = out "\\n"
        else if (c == "\r") out = out "\\r"
        else if (b < 32 || b == 127) out = out sprintf("\\x%02x", b)
        else if (b < 128) out = out c
        else if ((m = esc_utf8(s, i, n))) { out = out substr(s, i, m); i += m - 1 }
        else out = out sprintf("\\x%02x", b)
    }
    return out
}
function esc_utf8(s, i, n,    b, m, lo, hi, k, c) {
    b = esc_ord[substr(s, i, 1)]
    if (b >= 194 && b <= 223) m = 2; else if (b >= 224 && b <= 239) m = 3; else if (b >= 240 && b <= 244) m = 4; else return 0
    if (i + m - 1 > n) return 0
    lo = b == 224 ? 160 : b == 240 ? 144 : 128; hi = b == 237 ? 159 : b == 244 ? 143 : 191
    c = esc_ord[substr(s, i + 1, 1)]; if (c < lo || c > hi) return 0
    for (k = 2; k < m; k++) { c = esc_ord[substr(s, i + k, 1)]; if (c < 128 || c > 191) return 0 }
    return m
}

# A job's comment is KEY=VALUE or TEXT items joined by commas, a blank, control byte, comma or % that starts no %XX written %XX.
# pdec(S) undoes %XX; cget(C, KEY) is the first KEY of C; job_comment(C, LINE) is C, else the --comment of the submit line; mine(C,
# DIR, ROOT) is whether C names the project ROOT or DIR is ROOT or in it
function pdec(s,    out, i, h) {
    while ((i = index(s, "%")) > 0) {
        h = tolower(substr(s, i + 1, 2))
        if (h !~ /^[0-9a-f][0-9a-f]$/) { out = out substr(s, 1, i); s = substr(s, i + 1); continue }
        out = out substr(s, 1, i - 1) sprintf("%c", (index("0123456789abcdef", substr(h, 1, 1)) - 1) * 16 + index("0123456789abcdef", substr(h, 2, 1)) - 1); s = substr(s, i + 3)
    }
    return out s
}
function cget(c, key,    n, i, it) {
    n = split(c, it, ",")
    for (i = 1; i <= n; i++) if (index(it[i], key "=") == 1) return pdec(substr(it[i], length(key) + 2))
    return ""
}
function job_comment(c, line,    i) {
    if (c != "" && c != "(null)") return c
    line = " " line
    if ((i = index(line, " --comment=")) > 0) line = substr(line, i + 11)
    else if ((i = index(line, " --comment ")) > 0) { line = substr(line, i + 11); sub(/^ +/, "", line) }
    else return ""
    sub(/[ \t\n\037].*/, "", line)
    return line
}
function mine(c, dir, root,    p) {
    p = cget(c, "project")
    return (p != "" && p "" == root "") || dir "" == root "" || index(dir, root "/") == 1
}

# starts(L): whether L begins a record of squeue or sacct, whose first field is a job; else it is the rest of the record before it,
# whose last field held a newline, and is joined to it by the byte \037
function starts(l,    i) {
    i = index(l, "@@")
    return i > 1 && substr(l, 1, i - 1) ~ /^[0-9]+([_+.][^ ]*)?$/
}

# cut(R, N, F): F[1] to F[N], the fields of the record R that @@ joins, the last with the rest of R
function cut(r, n, f,    i, k) {
    for (i = 1; i < n && (k = index(r, "@@")) > 0; i++) { f[i] = substr(r, 1, k - 1); r = substr(r, k + 2) }
    f[i] = r
    while (++i <= n) f[i] = ""
}

# secs(T): the seconds of a time such as 1-02:03:04, 02:03 or 00:02.002
function secs(t,    d, p, n) {
    if (t == "") return 0
    d = 0; if ((n = index(t, "-")) > 0) { d = substr(t, 1, n - 1); t = substr(t, n + 1) }
    n = split(t, p, ":")
    return d * 86400 + (n == 3 ? p[1] * 3600 + p[2] * 60 + p[3] : n == 2 ? p[1] * 60 + p[2] : p[1]) + 0
}

# tres(S, KEY): the value of KEY in a list such as cpu=4,gres/gpu=1, nothing without it
function tres(s, key,    n, i, kv) {
    n = split(s, kv, ",")
    for (i = 1; i <= n; i++) if (index(kv[i], key "=") == 1) return substr(kv[i], length(key) + 2)
    return ""
}

# lev(A, B): the edit distance of two words, case aside
function lev(a, b,    la, lb, i, j, d, x, y) {
    a = tolower(a); b = tolower(b); la = length(a); lb = length(b)
    for (j = 0; j <= lb; j++) d[0, j] = j
    for (i = 1; i <= la; i++) {
        d[i, 0] = i
        for (j = 1; j <= lb; j++) {
            x = d[i - 1, j - 1] + (substr(a, i, 1) != substr(b, j, 1))
            y = d[i - 1, j] + 1; if (y < x) x = y
            y = d[i, j - 1] + 1; if (y < x) x = y
            d[i, j] = x
        }
    }
    return d[la, lb]
}

function say(s) { print "slurmctl: " s > "/dev/stderr" }

# has(ID): a row of the job or task ID is there, also when --state leaves it out; absent(WHAT, IDS): an error for each of IDS that no
# row is of, is a task of or is the job of, with the nearest of the ids in KNOWN; whether there is one
function has(id,    j) { row_of[id] = KNOWN[id] = 1; j = id; sub(/_.*/, "", j); job_of[j] = 1 }
function absent(what, ids,    a, n, i, j, k, s, best, least, bad) {
    n = split(ids, a, " ")
    for (i = 1; i <= n; i++) {
        j = a[i]; sub(/_.*/, "", j)
        if ((a[i] in row_of) || (j in row_of) || (a[i] in job_of)) continue
        best = ""
        for (k in KNOWN) { s = lev(a[i], k); if (best == "" || s < least || (s == least && k "" < best "")) { best = k; least = s } }
        say(what ": no job " a[i] (best == "" ? "" : "; did you mean " best "?")); bad = 1
    }
    return bad + 0
}

# help_option(L): TAKES and LONG of the option that the line L of sbatch --help lists, by its long and its short spelling: TAKES is 1
# for a required value, o for an optional one given only with =, 0 for none; LONG is the long spelling
function help_option(s,    short, long, rest, takes) {
    if (s !~ /^ +-/ || index(s, "-") > 9) return
    sub(/^ +/, "", s); short = ""
    if (s ~ /^-[A-Za-z0-9],? +--/) { short = substr(s, 1, 2); s = substr(s, 3); sub(/^,? +/, "", s) }
    if (s !~ /^--[A-Za-z0-9]/) return
    long = s; sub(/[^-A-Za-z0-9].*/, "", long); rest = substr(s, length(long) + 1)
    takes = (rest ~ /^=/ ? 1 : rest ~ /^\[=/ ? "o" : 0)
    if (!(long in LONG)) { TAKES[long] = takes; LONG[long] = long }
    if (short != "" && !(short in LONG)) { TAKES[short] = (takes == 1 ? 1 : 0); LONG[short] = long }
}

# opts(S, I): the OUT, ERR and SCRIPT that sbatch reads from word I of S on by TAKES and LONG; directives(F): the words of the
# #SBATCH lines of the script F, which end at its first command
function opts(s, i,    w, n, o, v, k, c) {
    n = split(s, w, /[ \t]+/)
    for (; i <= n; i++) {
        if ((o = w[i]) == "") continue
        if (o == "--" || o !~ /^-./) { SCRIPT = o == "--" ? w[i + 1] : o; return }
        v = ""
        if (o ~ /^--/) { if ((k = index(o, "="))) { v = substr(o, k + 1); o = substr(o, 1, k - 1) } else if (TAKES[o] == 1) v = w[++i] }
        else for (k = 2; k <= length(o); k++) if (TAKES[c = "-" substr(o, k, 1)] == 1) { v = k < length(o) ? substr(o, k + 1) : w[++i]; o = LONG[c]; break }
        if (o == "--wrap") return
        if (o == "--output") OUT = v; else if (o == "--error") ERR = v
    }
}
function directives(f,    s, n, out) {
    while ((getline s < f) > 0) {
        if (++n == 1 && s ~ /^#!/) continue
        if (s ~ /^#SBATCH[ \t]/) { sub(/^#SBATCH[ \t]+/, "", s); sub(/[ \t]+#.*/, "", s); out = out " " s; continue }
        if (s !~ /^[ \t]*(#|$)/) break
    }
    close(f)
    return out
}

# first_host(L): the first host of a list such as a[1-3,05],b; expand(P, JOB, TASK, RAW, NAME, NODE, DIR): the file of the output
# pattern P in DIR, with \001 for a field that Slurm alone fills in
function first_host(l,    pre, r, c) {
    if (l ~ /^(|None|None assigned|\(null\))$/) return ""
    c = index(l, ",")
    if (!match(l, /\[[^]]*\]/) || (c && c < RSTART)) { sub(/,.*/, "", l); return l }
    pre = substr(l, 1, RSTART - 1); r = substr(l, RSTART + 1, RLENGTH - 2); sub(/[-,].*/, "", r)
    return pre r
}
function expand(p, job, task, raw, name, node, dir,    o, w, c, v) {
    if (p ~ /^(|\(null\))$/) return ""
    if (p !~ /^\//) { if (dir ~ /^(|\(null\))$/) return ""; p = dir "/" p }
    o = ""
    while (p != "") {
        if (substr(p, 1, 2) == "%%") { o = o "%"; p = substr(p, 3); continue }
        if (!match(p, /^%[0-9]*[A-Za-z]/)) { o = o substr(p, 1, 1); p = substr(p, 2); continue }
        w = substr(p, 2, RLENGTH - 2) + 0; c = substr(p, RLENGTH, 1); p = substr(p, RLENGTH + 1)
        v = c == "j" ? raw : c == "A" ? job : c == "a" ? (task == "" ? "4294967294" : task) : c == "b" ? (task == "" ? "4" : task % 10) : \
            c == "x" ? name : c == "u" ? ENVIRON["USER"] : c == "N" ? node : ""
        if (v == "") v = "\001"
        else if (c ~ /[jAab]/) while (length(v) < w) v = "0" v
        o = o v
    }
    return o
}
