# logs.awk: ID TAB STATE TAB END TAB STREAM TAB FILE of the out and the err of each started task, for files.sh. The input is what
# sbatch --help prints, where sacct has no StdOut, a line squeue and the answer of squeue, a line sacct and that of sacct; "squeue
# failed" or "sacct failed" stands where there is none. ids or root choose the jobs as in jobs.awk, an id also as JOB.err. Slurm keeps
# the file of a stream, else the submit line, the #SBATCH lines of the script or the default of Slurm tell it; \001 in it stands for
# a text that Slurm alone knows.

BEGIN {
    OFS = "\t"
    n = split(ids, a, " ")
    for (i = 1; i <= n; i++) { t = a[i]; sub(/\..*/, "", t); if (index(t, "_")) wtask[t] = 1; else wjob[t] = 1 }
}

$0 == "squeue" { from = $0; next }
$0 == "sacct" { put(); from = $0; next }
$0 == "squeue failed" { say("squeue failed; the logs of queued jobs are read from accounting"); next }
$0 == "sacct failed" { put(); say("sacct failed; logs are missing"); next }
from == "" { help_option($0); help = 1; next }
starts($0) { put(); r = $0; next }
r != "" { r = r "\037" $0 }
END { put() }

# put(): the record in r, of squeue ID JOB NODES STDOUT STDERR, of sacct ID JOB STATE END NAME NODES FOLDER COMMENT, its two files where
# it has them, and the submit line
function put(    f, last, id, st, job, task, k, line, raw, node, o, e) {
    if (r == "") return
    if (from == "squeue") { cut(r, 6, f); r = ""; qraw[f[1]] = f[2]; qnode[f[1]] = f[3]; qout[f[1]] = f[4]; qerr[f[1]] = f[5]; return }
    last = help ? 9 : 11; cut(r, last, f); r = ""
    id = f[1]; st = f[3]; sub(/ .*/, "", st)
    if (id ~ /\[/ || st == "PENDING") return
    job = id; task = ""; if ((k = index(id, "_")) > 0) { job = substr(id, 1, k - 1); task = substr(id, k + 1) }
    line = f[last]
    if (n) { if (!(job in wjob) && !(id in wtask)) return }
    else if (root != "" && !mine(job_comment(f[8], line), f[7], root)) return
    if (line ~ /^([^ ]*\/)?(srun|salloc)( |$)/) return
    raw = f[2]; node = first_host(f[6])
    if (id in qout) { o = qout[id]; e = qerr[id]; raw = qraw[id]; if (qnode[id] != "") node = first_host(qnode[id]) }
    else if (!help) { o = f[9]; e = f[10] }
    else {
        if (!(job in lo)) {
            SCRIPT = ""; opts(line, 2); OUT = ERR = ""
            if (SCRIPT != "") opts(directives(SCRIPT ~ /^\// ? SCRIPT : f[7] "/" SCRIPT), 1)
            opts(line, 2); lo[job] = OUT; le[job] = ERR
        }
        o = lo[job]; e = le[job]
    }
    if (o ~ /^(|\(null\))$/) o = (task == "" ? "slurm-%j.out" : "slurm-%A_%a.out")
    if (e ~ /^(|\(null\))$/) e = o
    o = expand(o, job, task, raw, f[5], node, f[7]); e = expand(e, job, task, raw, f[5], node, f[7])
    if (o != "") print id, st, f[4], "out", o
    if (e != "") print id, st, f[4], "err", e
}
