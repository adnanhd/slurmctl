# usage.sh: what jobs use of their CPUs, memory, disks, network and GPUs, against what they asked for.

# gpu_step JOBID NODES: STEP, the command of one sample on each node of a running job, in a step that overlaps it
gpu_step() {
  STEP=(srun --overlap "--jobid=$1" "--nodes=$2" --ntasks-per-node=1 --label nvidia-smi
    --query-gpu=index,utilization.gpu,memory.used --format=csv,noheader,nounits)
}

# gpu_samples: KEY TAB util TAB used MiB TAB time for each GPU of the allocations on stdin, KEY RAW NODES of each
gpu_samples() {
  local now key raw nodes STEP LIMIT=60 all
  all=$(cat)
  if [ "$(wc -l <<<"$all")" -gt 4 ]; then gpu_step ID N; echo_line "$(wc -l <<<"$all") times" "${STEP[@]}"; ECHO=; fi
  while IFS=$'\t' read -r key raw nodes _; do
    [ -n "$key" ] || continue
    now=$(date +%s)
    gpu_step "$raw" "$nodes"
    wrap "${STEP[@]}" </dev/null 2>/dev/null |
      awk -F', *' -v OFS='\t' -v key="$key" -v now="$now" 'NF >= 3 { print key, $2, $3, now; n++ } END { exit !n }' ||
      say "$key: no GPU sample from srun --overlap and nvidia-smi"
  done <<<"$all"
}

# gpu_series JOB...: JOB_TASK or JOB TAB util TAB used MiB TAB time for each sample in the <job>.gpu.tsv and
# <job>_<task>.gpu.tsv of the jobs; a last line that a sampler is still writing, without its newline, is left out
gpu_series() {
  local p job
  day_logs | awk -F'\t' -v OFS='\t' -v jobs=" $* " '$1 ~ /^[0-9]+(_[0-9]+)?\.gpu\.tsv$/ { j = $1; sub(/[._].*/, "", j); if (index(jobs, " " j " ")) print j, $4 }' |
    while IFS=$'\t' read -r job p; do
      { cat -- "$p" || true; echo; } | sed '$d' |
        awk -F'\t' -v OFS='\t' -v job="$job" 'NF >= 6 { print ($2 == "-" ? job : job "_" $2), $5, $6, $1 }'
    done
}

cmd_list_usage() {
  parse_args "list usage" "$@"
  local root acct running a rows
  root=$(project_root)
  for a in ${ARGS[@]+"${ARGS[@]}"}; do valid_id "$a" || usage_error "list usage: not a job id: $a"; done
  task_ids
  acct_jobs "list usage" ${ARGS[@]+"${ARGS[@]}"}
  acct=$(accounting A JobID,JobIDRaw,State,ElapsedRaw,AllocCPUS,NNodes,TotalCPU,ReqMem,MaxRSS,AveRSS,TRESUsageInTot,TRESUsageOutTot,TRESUsageInAve,TRESUsageInMax,AllocTRES,WorkDir,Comment,SubmitLine \
    "${ACCT[@]}") || die "list usage: sacct failed"
  # the allocations of the ids, or of this project by the project of their comment or their working folder, with steps
  acct=$([ -z "$acct" ] || ROOT=$root LC_ALL=C awk -F'\t' -v ids="${ARGS[*]-}" "$AWK_COMMENT"'
    BEGIN { root = ENVIRON["ROOT"]
            n = split(ids, a, " "); for (i = 1; i <= n; i++) if (a[i] ~ /_/) task[a[i]] = 1; else job[a[i]] = 1 }
    { alloc = $2; sub(/\..*/, "", alloc); master = alloc; sub(/_.*/, "", master)
      if (n) { if (!(master in job) && !(alloc in task)) next }
      else if (!(alloc in sel)) { line = $19; for (i = 20; i <= NF; i++) line = line "\t" $i; sel[alloc] = mine(job_comment($18, line), $17, root) }
      if (!n && !sel[alloc]) next
      print substr($0, 3) }' <<<"$acct")
  [ -n "$acct" ] || return 0
  # KEY RAW NODES GPUS of each running allocation
  running=$(awk -F'\t' '$1 !~ /\./ && $3 == "RUNNING" { g = 0; n = split($15, t, ","); for (i = 1; i <= n; i++) if (t[i] ~ /^gres\/gpu=/) g = substr(t[i], 10); print $1 "\t" $2 "\t" $6 "\t" g }' <<<"$acct")
  rows=$({
    sed 's/^/A\t/' <<<"$acct"
    if [ -n "$running" ]; then
      sed 's/^/M\t/' <<<"$running"
      # sstat has no other delimiter than |; the number of the last task of an array names all of it, so a step can come twice
      wrap sstat -n -P -a -j "$(cut -f2 <<<"$running" | paste -sd,)" -o JobID,TRESUsageInTot,TRESUsageOutTot,MaxRSS,AveRSS </dev/null |
        awk -F'|' -v OFS='\t' '!seen[$1]++ { $1 = $1; print "T", $0 }' || say "sstat failed; running jobs show what accounting holds"
    fi
    if [ -n "${OPT[gpu]-}" ] && [ -n "$running" ]; then
      awk -F'\t' '$4 > 0' <<<"$running" | gpu_samples | sed 's/^/G\t/'
    fi
    gpu_series $(awk -F'\t' '$1 !~ /\./ { j = $1; sub(/_.*/, "", j); if (!seen[j]++) print j }' <<<"$acct") | sed 's/^/H\t/'
  } | awk -F'\t' -v OFS='\t' -v cpu_low="$(conf usage.cpu_low)" -v mem_low="$(conf usage.mem_low)" \
      -v gpu_low="$(conf usage.gpu_low)" -v spike="$(conf usage.spike)" -v min_elapsed="$(conf usage.min_elapsed)" '
    function secs(s,   d, p, n) {
      if (s == "") return 0; d = 0
      if (s ~ /-/) { d = substr(s, 1, index(s, "-") - 1); s = substr(s, index(s, "-") + 1) }
      n = split(s, p, ":"); return d * 86400 + (n == 3 ? p[1] * 3600 + p[2] * 60 + p[3] : n == 2 ? p[1] * 60 + p[2] : p[1]) + 0
    }
    function bytes(s,   u, v) {
      if (s == "") return 0; u = substr(s, length(s)); v = s + 0
      return u == "K" ? v * 1024 : u == "M" ? v * 1048576 : u == "G" ? v * 1073741824 : u == "T" ? v * 1099511627776 : v
    }
    function tres(s, key,   n, i, kv) { n = split(s, kv, ","); for (i = 1; i <= n; i++) if (index(kv[i], key "=") == 1) return substr(kv[i], length(key) + 2); return "" }
    function hms(s,   d) { d = int(s / 86400); s -= d * 86400; return (d ? d "-" : "") sprintf("%02d:%02d:%02d", int(s / 3600), int(s % 3600 / 60), s % 60) }
    function num(v) { return v > 0 ? sprintf("%.0f", v) : "-" }
    function step(k, cpu, in_, out, max, ave) {
      c[k] += secs(cpu); if (bytes(max) > mx[k]) mx[k] = bytes(max); if (bytes(ave) > av[k]) av[k] = bytes(ave)
      rd[k] += tres(in_, "fs/disk"); wr[k] += tres(out, "fs/disk")
      if (tres(in_, "ic/ofed") != "") { net[k] += tres(in_, "ic/ofed"); hasnet[k] = 1 }
    }
    $1 == "A" && $2 !~ /\./ {
      k = $2; order[++no] = k; st[k] = $4; el[k] = $5; cpus[k] = $6; nodes[k] = $7; tot[k] = secs($8)
      req = $9; u = substr(req, length(req)); if (u == "c" || u == "n") req = substr(req, 1, length(req) - 1)
      mreq[k] = bytes(req) * (u == "c" ? $6 : u == "n" ? $7 : 1)
      g = tres($16, "gres/gpu"); gpus[k] = (g == "" ? 0 : g); next
    }
    $1 == "A" { k = $2; sub(/\..*/, "", k); step(k, tres($12, "cpu"), $12, $13, $10, $11)
                gu = tres($14, "gres/gpuutil"); if (gu + 0 > tgu[k]) tgu[k] = gu; gm = tres($15, "gres/gpumem"); if (bytes(gm) > tgm[k]) tgm[k] = bytes(gm); next }
    $1 == "M" { key[$3] = $2; next }
    $1 == "T" { r = $2; sub(/\..*/, "", r); k = (r in key ? key[r] : r in st ? r : ""); if (k == "") next
                if (!(k in live)) { live[k] = 1; c[k] = mx[k] = av[k] = rd[k] = wr[k] = 0 }
                step(k, tres($3, "cpu"), $3, $4, $5, $6); next }
    # a live sample of a running job (G) stands for its whole series (H)
    $1 == "G" || ($1 == "H" && !(($2) in sampled)) {
      k = $2; if ($1 == "G") sampled[k] = 1
      gs[k] += $3; gn[k]++; if ($3 + 0 > gx[k]) gx[k] = $3 + 0; m = (gt[k SUBSEP $5] += $4); if (m > gm_[k]) gm_[k] = m; next
    }
    END {
      for (i = 1; i <= no; i++) {
        k = order[i]; e = el[k] + 0; cpu = (k in live || tot[k] == 0 ? c[k] : tot[k])
        use = (e > 0 && cpus[k] > 0 ? cpu / (e * cpus[k]) : -1)
        guse = (gn[k] ? gs[k] / gn[k] / 100 : tgu[k] > 0 ? tgu[k] / 100 : -1)
        gmem = (gn[k] ? gm_[k] * 1048576 : tgm[k])
        f = ""
        if (e >= min_elapsed + 0) {
          if (cpu_low != "" && use >= 0 && use < cpu_low + 0) f = f ",cpu-low"
          if (mem_low != "" && mreq[k] > 0 && mx[k] > 0 && mx[k] / mreq[k] < mem_low + 0) f = f ",mem-low"
          if (gpu_low != "" && gpus[k] > 0 && guse >= 0 && guse < gpu_low + 0) f = f ",gpu-low"
          if (spike != "" && av[k] > 0 && mx[k] > spike * av[k]) f = f ",mem-spike"
          if (spike != "" && gn[k] > 1 && gs[k] > 0 && gx[k] > spike * gs[k] / gn[k]) f = f ",gpu-spike"
        }
        print k, st[k], hms(e), cpus[k], (use >= 0 ? sprintf("%.2f", use) : "-"), num(mreq[k]), num(mx[k]), num(av[k]),
          num(rd[k]), num(wr[k]), (hasnet[k] ? num(net[k]) : "-"), gpus[k], (guse >= 0 ? sprintf("%.2f", guse) : "-"),
          num(gmem), (f == "" ? "-" : substr(f, 2))
      }
    }' | sort -s -t "$TAB" -k1,1V)
  printf '%s' "${rows:+$rows$'\n'}" | output ID STATE ELAPSED CPUS CPU_USE MEM_REQ MEM_MAX MEM_AVE READ WRITE NET GPUS GPU_USE GPU_MEM FLAGS
  missing_ids "list usage" "$rows"
}
