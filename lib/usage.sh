# usage.sh: what jobs use of their CPUs, memory, disks, network and GPUs, against what they asked for.

cmd_list_usage() {
  parse_args "list usage" "$@"
  local a k line running raws key raw nodes gpus L
  local -a vars=()
  for a in ${ARGS[@]+"${ARGS[@]}"}; do valid_id "$a" || usage_error "list usage: not a job id: $a"; done
  task_ids
  acct_jobs "list usage" ${ARGS[@]+"${ARGS[@]}"}
  if [ ${#ARGS[@]} -gt 0 ]; then vars=("ids=${ARGS[*]}"); else vars=("root=$(project_root)"); fi
  # sstat and a step on the nodes of a job ask for the numbers of the running tasks: squeue has them, and sacct with their GPUs
  heading "find the running tasks"
  if [ -z "${OPT[gpu]-}" ]; then
    line="$(quoted squeue -a -u "$USER" -h -r -t RUNNING -o "%F_%K$SEP%A$SEP%Z$SEP%k") | $(program queue fields=2 "${vars[@]}")"
  else
    line=$(quoted sacct -n -P "--delimiter=$SEP" -X -s RUNNING "${ACCT[@]:0:2}" -o JobID,JobIDRaw,NNodes,AllocTRES,WorkDir,Comment,SubmitLine)
    line+=" | $(program queue fields=4 "${vars[@]}")"
  fi
  running=$(asked "$line" </dev/null) || say "the running tasks are not known; their use is what accounting holds"
  raws=$(cut -f2 <<<"$running" | sed '/^$/d' | paste -sd,)
  line="{ $(quoted sacct -n -P "--delimiter=$SEP" "${ACCT[@]}" -o "JobID,JobIDRaw,State,ElapsedRaw,AllocCPUS,NNodes,TotalCPU,ReqMem,MaxRSS,AveRSS,TRESUsageInTot,TRESUsageOutTot,TRESUsageInAve,TRESUsageInMax,AllocTRES,WorkDir,Comment,SubmitLine") || echo sacct failed"
  if [ -n "$raws" ]; then
    line+="; echo sstat; $(quoted sstat -n -P -a -j "$raws" -o JobID,TRESUsageInTot,TRESUsageOutTot,MaxRSS,AveRSS) || echo sstat failed"
  fi
  if [ -n "${OPT[gpu]-}" ]; then
    while IFS=$'\t' read -r key raw nodes gpus; do
      [[ ,$gpus, =~ ,gres/gpu=[1-9] ]] || continue
      line+="; echo srun $key; $(quoted timeout 60 srun --overlap "--jobid=$raw" "--nodes=$nodes" --ntasks-per-node=1 --label \
        nvidia-smi --query-gpu=index,utilization.gpu,memory.used --format=csv,noheader,nounits) </dev/null 2>/dev/null"
    done <<<"$running"
  fi
  L=$(logs_dir)
  [ ! -d "$L" ] || line+="; $(quoted find "$L" -mindepth 2 -maxdepth 2 -type f -name '*.gpu.tsv')"
  for k in cpu_low mem_low gpu_low spike min_elapsed; do
    [ "${CONF[usage.$k]}" = "${DEF[usage.$k]}" ] || vars+=("$k=${CONF[usage.$k]:-off}")
  done
  heading "list the usage of $(whose)"
  listed usage "$line; } | $(program usage "${vars[@]}") | sort -V"
}
