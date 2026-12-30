# table.awk: the records of a list as a table under the header of list, each column as wide as its longest field; headed leaves the
# header out, and color colours the states. Without list, as in a pipe, the records stay as they are but for the colours. When
# slurmctl runs it, it names a file in SLURMCTL_KEEP, which gets the records for the completion.

BEGIN {
    FS = "\t"
    head["jobs"] = "ID STATE TASKS NAME PARTITION SUBMITTED START ELAPSED NODES REASON COMMIT COMMAND COMMENT"
    head["tasks"] = head["watch"] = "ID STATE START ELAPSED NODES REASON EXIT END NAME CPUS QOS LIMIT"
    head["settings"] = "ID KEY VALUE"
    head["usage"] = "ID STATE ELAPSED CPUS CPU_USE MEM_REQ MEM_MAX MEM_AVE READ WRITE NET GPUS GPU_USE GPU_MEM FLAGS"
    head["nodes"] = "NODE PARTITION STATE CPUS_FREE CPUS GPUS_FREE GPUS MEM_FREE_MB MEM_MB REASON GPU_TYPES FEATURES"
    head["partitions"] = "PARTITION AVAIL TIMELIMIT NODES_A/I/O/T CPUS_A/I/O/T"
    head["qos"] = "QOS PRIORITY MAXWALL MAXTRESPU MAXTRESPA MAXJOBSPU MAXSUBMITPU GRPTRES"
    head["accounts"] = "ACCOUNT CLUSTER"
    head["allocation"] = "ID LIMIT TRES USED GRANTED FREE"
    head["logs"] = "ID SIZE MODIFIED PATH"
    head["config"] = "KEY VALUE ORIGIN"
    n = split(head[list], h, " ")
    for (i = 1; i <= n; i++) w[i] = length(h[i])
    if (list == "watch") { w[1] = 12; w[2] = 13 }  # for the records to come
    keep = ENVIRON["SLURMCTL_KEEP"]
}

keep != "" { print > keep }
!n { for (i = 1; i <= NF; i++) printf "%s%s", (i > 1 ? "\t" : ""), paint($i); printf "\n"; next }
{ rows[NR] = $0; for (i = 1; i <= NF; i++) if (length($i) > w[i]) w[i] = length($i); if (NF > n) n = NF }

END {
    if (!NR || !n) exit
    for (i = 1; i <= n && !headed; i++) printf "%s%-*s%s", (i > 1 ? "  " : ""), (i < n ? w[i] : 0), h[i], (i < n ? "" : "\n")
    for (r = 1; r <= NR; r++) {
        m = split(rows[r], f, "\t")
        for (i = 1; i <= m; i++) printf "%s%s%*s", (i > 1 ? "  " : ""), paint(f[i]), (i < m ? w[i] - length(f[i]) : 0), ""
        printf "\n"
    }
}

function paint(s) {
    if (color != 1) return s
    if (s ~ /^(COMPLETED|idle)$/) return "\033[32m" s "\033[0m"
    if (s ~ /^(RUNNING|mixed|COMPLETING)/) return "\033[33m" s "\033[0m"
    if (s ~ /^(PENDING|allocated|REQUEUED)/) return "\033[34m" s "\033[0m"
    if (s ~ /^(FAILED|TIMEOUT|OUT_OF_MEMORY|NODE_FAIL|BOOT_FAIL|DEADLINE|CANCELLED|PREEMPTED|drain|down|fail)|-(low|spike)/) return "\033[31m" s "\033[0m"
    return s
}
