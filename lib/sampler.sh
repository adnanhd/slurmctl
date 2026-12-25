# sampler.sh DIR SECONDS: started by a job that submit sent, beside its command: a sample of each GPU every SECONDS, until
# the command has ended, appended to DIR/<job>.gpu.tsv, or for a task of an array to DIR/<job>_<task>.gpu.tsv, so that no
# two nodes append to one file. In a job without a GPU it ends at once.
[ -n "${SLURM_JOB_GPUS-}" ] || exit 0
file=$1/${SLURM_ARRAY_JOB_ID:-$SLURM_JOB_ID}${SLURM_ARRAY_TASK_ID:+_$SLURM_ARRAY_TASK_ID}.gpu.tsv
while kill -0 "$PPID" 2>/dev/null; do
  nvidia-smi --query-gpu=index,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null |
    sed "s/, /\t/g; s/^/$(date +%s)\t${SLURM_ARRAY_TASK_ID:--}\t$(hostname -s)\t/" >>"$file"
  sleep "$2"
done
