# queue.awk: the ids that a list asks for in its next call: the first fields of each record of squeue or sacct whose job is one of ids,
# or is of the project root. After them, fields in number, a record has the working folder, the comment and, from sacct, the submit
# line of its job.

BEGIN {
    n = split(ids, a, " ")
    for (i = 1; i <= n; i++) if (index(a[i], "_")) task[a[i]] = 1; else job[a[i]] = 1
}
starts($0) { put(); r = $0; next }
r != "" { r = r "\037" $0 }
END { put() }

function put(    f, i, j, s) {
    if (r == "") return
    cut(r, fields + 3, f); r = ""
    sub(/_N\/A$/, "", f[1]); j = f[1]; sub(/_.*/, "", j)
    if (n ? !(f[1] in task) && !(j in job) : !mine(job_comment(f[fields + 2], f[fields + 3]), f[fields + 1], root)) return
    s = f[1]; for (i = 2; i <= fields; i++) s = s "\t" f[i]
    print s
}
