# usage.awk: the records of list usage. The input is the answer of sacct, or "sacct failed"; after a line sstat that of sstat, or
# "sstat failed"; after a line "srun ID" what nvidia-smi printed in a step of the running job ID; and the paths of GPU series, of
# which those of the jobs listed are read. ids or root choose the jobs as in jobs.awk. cpu_low, mem_low, gpu_low, spike and
# min_elapsed are the settings of usage where they are not the shipped ones, and off for an empty one.

BEGIN {
    OFS = "\t"
    cpu_low = given(cpu_low, 0.5); mem_low = given(mem_low, 0.25); gpu_low = given(gpu_low, 0.3)
    spike = given(spike, 4); min_elapsed = given(min_elapsed, 600)
    n = split(ids, a, " "); for (i = 1; i <= n; i++) if (a[i] ~ /_/) task[a[i]] = 1; else job[a[i]] = 1
}
function given(v, shipped) { return v == "" ? shipped : v == "off" ? "" : v }

$0 == "sacct failed" { r = ""; say("list usage: sacct failed"); failed = 1; exit 1 }
$0 == "sstat" { put(); from = "sstat"; next }
$0 == "sstat failed" { say("sstat failed; running jobs show what accounting holds"); next }
/^srun [0-9]+(_[0-9]+)?$/ { put(); unsampled(); from = "srun"; of = $2; look++; next }
/^\/.*\.gpu\.tsv$/ { put(); series[++nseries] = $0; next }
from == "" { if (starts($0)) { put(); r = $0 } else if (r != "") r = r "\037" $0; next }

# sstat has no other delimiter than |, and lists a step of an array once for each task that names it
from == "sstat" { split($0, f, "|"); if (!(f[1] in stat)) { stat[f[1]] = 1; live_step(f) } next }

from == "srun" && split($0, f, /, */) >= 3 { sample(of, f[2], f[3], look); sampled[of] = 1 }

END {
    if (failed) exit 1
    put(); unsampled()
    for (i = 1; i <= nseries; i++) read_series(series[i])
    for (i = 1; i <= no; i++) {
        k = order[i]; e = el[k] + 0; cpu = (k in live || tot[k] == 0 ? c[k] : tot[k])
        use = (e > 0 && cpus[k] > 0 ? cpu / (e * cpus[k]) : -1)
        guse = (gn[k] ? gs[k] / gn[k] / 100 : tgu[k] > 0 ? tgu[k] / 100 : -1)
        gmem = (gn[k] ? gm_[k] * 1048576 : tgm[k])
        flags = ""
        if (e >= min_elapsed + 0) {
            if (cpu_low != "" && use >= 0 && use < cpu_low + 0) flags = flags ",cpu-low"
            if (mem_low != "" && mreq[k] > 0 && mx[k] > 0 && mx[k] / mreq[k] < mem_low + 0) flags = flags ",mem-low"
            if (gpu_low != "" && gpus[k] > 0 && guse >= 0 && guse < gpu_low + 0) flags = flags ",gpu-low"
            if (spike != "" && av[k] > 0 && mx[k] > spike * av[k]) flags = flags ",mem-spike"
            if (spike != "" && gn[k] > 1 && gs[k] > 0 && gx[k] > spike * gs[k] / gn[k]) flags = flags ",gpu-spike"
        }
        has(k)
        print k, st[k], hms(e), cpus[k], (use >= 0 ? sprintf("%.2f", use) : "-"), num(mreq[k]), num(mx[k]), num(av[k]),
            num(rd[k]), num(wr[k]), (hasnet[k] ? num(net[k]) : "-"), gpus[k], (guse >= 0 ? sprintf("%.2f", guse) : "-"),
            num(gmem), (flags == "" ? "-" : substr(flags, 2))
    }
    exit absent("list usage", ids)
}

# put(): the record of sacct in r, an allocation or a step of one, when it is of a job to list
function put(    f, k, m, req, u, g, gu) {
    if (r == "") return
    cut(r, 18, f); r = ""
    k = f[1]; sub(/\..*/, "", k); m = k; sub(/_.*/, "", m)
    if (n) { if (!(m in job) && !(k in task)) return }
    else { if (!(k in sel)) sel[k] = (root == "" || mine(job_comment(f[17], f[18]), f[16], root)); if (!sel[k]) return }
    if (f[1] !~ /\./) {
        order[++no] = k; listed[m] = 1; key[f[2]] = k; st[k] = f[3]; el[k] = f[4]; cpus[k] = f[5]; tot[k] = secs(f[7])
        req = f[8]; u = substr(req, length(req)); if (u == "c" || u == "n") req = substr(req, 1, length(req) - 1)
        mreq[k] = bytes(req) * (u == "c" ? f[5] : u == "n" ? f[6] : 1)
        g = tres(f[15], "gres/gpu"); gpus[k] = (g == "" ? 0 : g)
        return
    }
    step(k, tres(f[11], "cpu"), f[11], f[12], f[9], f[10])
    gu = tres(f[13], "gres/gpuutil"); if (gu + 0 > tgu[k]) tgu[k] = gu
    g = tres(f[14], "gres/gpumem"); if (bytes(g) > tgm[k]) tgm[k] = bytes(g)
}
function step(k, cpu, in_, out, max, ave) {
    c[k] += secs(cpu); if (bytes(max) > mx[k]) mx[k] = bytes(max); if (bytes(ave) > av[k]) av[k] = bytes(ave)
    rd[k] += tres(in_, "fs/disk"); wr[k] += tres(out, "fs/disk")
    if (tres(in_, "ic/ofed") != "") { net[k] += tres(in_, "ic/ofed"); hasnet[k] = 1 }
}

# live_step(F): a step of a running job by sstat, whose job number is that of the task; the first takes the place of what
# accounting holds
function live_step(f,    r, k) {
    r = f[1]; sub(/\..*/, "", r); k = (r in key ? key[r] : r in st ? r : ""); if (k == "") return
    if (!(k in live)) { live[k] = 1; c[k] = mx[k] = av[k] = rd[k] = wr[k] = 0 }
    step(k, tres(f[2], "cpu"), f[2], f[3], f[4], f[5])
}

# sample(K, UTIL, MIB, TIME): one GPU of the job K at TIME; the samples of a step stand for the whole series of its job
function sample(k, util, mib, time,    m) {
    gs[k] += util; gn[k]++; if (util + 0 > gx[k]) gx[k] = util + 0
    m = (gt[k SUBSEP time] += mib); if (m > gm_[k]) gm_[k] = m
}
function unsampled() { if (from == "srun" && !(of in sampled)) say(of ": no GPU sample from srun --overlap and nvidia-smi") }

# read_series(PATH): the samples in DAY/<job>.gpu.tsv or DAY/<job>_<task>.gpu.tsv of a listed job; a last line without its newline,
# which a sampler is still writing, is left out
function read_series(path,    name, j, cmd, line, last, had, f, m, i) {
    if (path !~ /\/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\/[0-9]+(_[0-9]+)?\.gpu\.tsv$/) return
    name = path; sub(/.*\//, "", name); j = name; sub(/[._].*/, "", j); if (!(j in listed)) return
    m = split(path, f, "'"); cmd = f[1]; for (i = 2; i <= m; i++) cmd = cmd "'\\''" f[i]
    cmd = "cat -- '" cmd "'; echo"
    while ((cmd | getline line) > 0) { if (had) one_sample(j, last); last = line; had = 1 }
    close(cmd)
}
function one_sample(j, line,    f, k) {
    if (split(line, f, "\t") < 6) return
    k = (f[2] == "-" ? j : j "_" f[2]); if (!(k in sampled)) sample(k, f[5], f[6], f[1])
}

function bytes(s,    u, v) {
    if (s == "") return 0; u = substr(s, length(s)); v = s + 0
    return u == "K" ? v * 1024 : u == "M" ? v * 1048576 : u == "G" ? v * 1073741824 : u == "T" ? v * 1099511627776 : v
}
function hms(s,    d) { d = int(s / 86400); s -= d * 86400; return (d ? d "-" : "") sprintf("%02d:%02d:%02d", int(s / 3600), int(s % 3600 / 60), s % 60) }
function num(v) { return v > 0 ? sprintf("%.0f", v) : "-" }
