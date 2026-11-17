# slurmctl

A bash Slurm job manager with per-project submission history, GPU monitoring, and tab completion. Each Slurm CLI (squeue, scontrol, sacct, sreport) is wrapped by one file in `lib/`; each subcommand is one file in `libexec/slurmctl/`.

## Install

```sh
make install                # installs to ~/.local
make install PREFIX=/opt    # custom prefix
make uninstall              # remove everything
```

This copies the dispatcher, `lib/` and `libexec/` to `PREFIX/share/slurmctl/` (with a `VERSION` file holding the commit), symlinks `PREFIX/bin/slurmctl` to it, and installs the bash, fish and zsh completions, a fish wrapper function (`PREFIX/share/fish/vendor_functions.d/slurmctl.fish`) and the manual page (`PREFIX/share/man/man1/slurmctl.1`, read with `man slurmctl`; man-db finds `~/.local/share/man` from `~/.local/bin` on `PATH`). Zsh has `/usr/local/share/zsh/site-functions` on its default `fpath`; for `~/.local`, add `fpath=(~/.local/share/zsh/site-functions $fpath)` before `compinit`.

The manual page and the zsh completion are generated from the source by `scripts/gen-docs.py`, which reads `slurmctl`, `libexec/slurmctl/` and `lib/` and never runs them; it also prints where the hand-written bash and fish completions disagree with the code. Rerun it after changing a command or an option; the page's prose is in `man/slurmctl.1.in`:

```sh
python3 scripts/gen-docs.py
```

`make patch` runs `patch.sh`, which applies the migrations in `patches/` to `~/.slurm` one version at a time, the current one kept in `~/.slurm/.version`.

## Usage

```
slurmctl <command> [options...]
slurmctl -j <JOBID> <command> [options...]
```

The project is the git top level of the current directory, or the current directory outside a repository; its history decides the current job when `-j` is not given. `slurmctl <command> --help` prints the help of one command; `slurmctl` alone prints the overview.

### Job Submitting

```sh
slurmctl submit train.slurm                    # submit and track in history
slurmctl submit train.slurm --array=0-99%8     # array job
slurmctl submit train.slurm --after 12345      # dependency (afterok)
slurmctl submit --wrap="python train.py"       # inline command
```

Git metadata (commit hash, branch, remote) is captured with each submission, and any other flag goes to sbatch. Output goes to `$SLURMCTL_LOG_DIR/%A_%a.out` and `.err` unless `-o`/`-e` or the script's `#SBATCH` lines say otherwise. A job that requests GPUs is wrapped so that `nvidia-smi` samples go to `<job>_<task>_gpu.csv` in the log directory.

### Job Listing

```sh
slurmctl list                      # your running/pending jobs (squeue)
slurmctl list --summary            # task count by state (array/single/wrap)
slurmctl list --failed             # failed task IDs (comma-separated)
slurmctl list --failed -v          # failed tasks with details
slurmctl list --completed          # completed task IDs
slurmctl list --running            # running task IDs
slurmctl list --pending            # pending task IDs
slurmctl list --cancelled          # cancelled task IDs
slurmctl list --timeout            # timed-out task IDs
slurmctl list --visual             # TUI bar chart of task states
slurmctl list --since yesterday    # all your jobs since yesterday (sacct)
slurmctl list --since 1h --failed  # jobs failed in last hour
```

Auto-detects array vs single vs wrap jobs. `--since`/`--until` without `-j`
switches to a sacct-backed global view across all your jobs. Datetimes
accept anything `sacct -S` accepts: `2026-04-14`, `yesterday`, `now-3days`, `1h`.

The state flags are `--failed` (FAILED only), `--completed`, `--running`,
`--pending`, `--cancelled`, `--timeout`, `--node-fail` and `--retryable`
(FAILED, TIMEOUT, OUT_OF_MEMORY, NODE_FAIL, BOOT_FAIL, DEADLINE); they
combine, and `list`, `status`, `cancel` and `history` share them.

### Job Status

```sh
slurmctl status                    # job state, runtime, resources (+ array summary)
slurmctl status --acct             # accounting details (sacct)
slurmctl status --eff              # resource efficiency (CPU, memory, GPU)
slurmctl status --eff --visual     # plus a TUI graph of GPU utilization (--task N)
slurmctl status --why              # why is this job pending?
slurmctl util                      # GPU/CPU/memory/disk use, average and peak
```

Falls back to sacct for completed jobs. Shows array task summary for array jobs. `util` reads GPU use from the monitoring CSVs and the rest from sacct.

### Job Control

```sh
slurmctl cancel                       # cancel current job
slurmctl cancel --all                 # cancel all active project jobs
slurmctl cancel -n kolyoz23           # cancel your jobs on a node
slurmctl cancel -p palamut-cuda       # cancel your jobs on a partition
slurmctl cancel --pending             # cancel only your pending jobs
slurmctl cancel --all --since 1h      # cancel project jobs submitted in last hour

slurmctl resubmit                     # resubmit failed tasks of current job
slurmctl resubmit --all               # resubmit all failed jobs from history
slurmctl resubmit --all -p PART       # resubmit failed jobs on a partition
slurmctl resubmit --all -n NODE       # resubmit failed jobs on a node
slurmctl resubmit --all --cancelled   # also include cancelled jobs
slurmctl resubmit --all --since yesterday   # only jobs submitted since yesterday

slurmctl throttle 4                   # ArrayTaskThrottle=4 on the current array job
```

`cancel` and `resubmit` accept `--since`/`--until` and state flags
(`--failed`, `--cancelled`, `--timeout`, `--node-fail` for resubmit, which
defaults to the retryable failures; any state flag for cancel).

### Output Viewing

```sh
slurmctl tail                      # tail stdout + stderr
slurmctl cat                       # full output
slurmctl head                      # first lines
slurmctl less                      # pager
slurmctl watch                     # live tail -f
slurmctl errors                    # recent stderr
```

Add `--no-out` for stderr only, `--no-err` for stdout only; other arguments of `tail` and `head` go to the viewer (`-n 20`, `-f`). Output files are found from the history, then `$SLURMCTL_LOG_DIR`, then `~/.slurm/`.

### Cluster Info

```sh
slurmctl nodes                     # per-node one-liner (sinfo)
slurmctl nodes -v                  # per-node with CPU/GPU/state detail
slurmctl nodes --group-by=gpu      # nodes grouped by free GPU count
slurmctl nodes --group-by=cpu      # nodes grouped by idle CPU count
slurmctl nodes --group-by=mem      # nodes grouped by total memory
slurmctl nodes --group-by=job      # your jobs grouped by node
slurmctl nodes -p kolyoz-cuda      # filter to partition
slurmctl jobs                      # same as nodes --jobs
slurmctl usage                     # your account's CPU hours by user today (sreport)
slurmctl usage --gpu --start now-7days
slurmctl usage --all               # every account on the cluster
slurmctl health                    # version, install path, project, cluster status
```

All `--group-by` modes support `-v` for per-node detail within groups. `usage` also takes `-a ACCT`, `--tres TRES`, `-t hours|minutes|percent` and `--end DT`.

### History

```sh
slurmctl history                   # submission log (newest first)
slurmctl history -n 5              # last 5 entries
slurmctl history --all             # include archived
slurmctl history --oneline         # one line per entry
slurmctl history --script NAME     # entries whose script name contains NAME
slurmctl history --failed          # only FAILED jobs
slurmctl history --since yesterday # jobs submitted since yesterday
slurmctl update                    # refresh states from sacct
slurmctl pop                       # archive current job
slurmctl clear                     # clear all history
slurmctl clean                     # remove output files
```

## Configuration

| Variable | Default | Description |
|---|---|---|
| `SLURMCTL_LOG_DIR` | `~/.slurm/log` | Output files, GPU CSVs and per-project history |
| `SLURMCTL_GPU_INTERVAL` | `30` | Seconds between GPU samples |
| `SLURMCTL_NO_GPU_MONITOR` | unset | When set, GPU jobs are submitted unwrapped |

History is stored per project at `$SLURMCTL_LOG_DIR/<project path, / written ->.slurm.log`, one JSON object per line.

## Tests

`make test` runs `tests/run.sh`: every command's `--help`, and the bash and fish completions against the parser, in a throwaway sandbox with stub Slurm commands, so no Slurm command runs.

## Project Structure

```
slurmctl                   # dispatcher: -j, --help, then libexec/slurmctl/<command>.sh
lib/common.sh              # shared config, colors, JSON helpers, history
lib/squeue.sh lib/scontrol.sh lib/sacct.sh lib/sreport.sh
                           # one API per Slurm CLI; sacct.sh holds the state filters
lib/gpu_monitor.sh         # nvidia-smi sampling for GPU jobs
lib/graphic.sh             # TUI charts for --visual
libexec/slurmctl/*.sh      # subcommand implementations
completions/ functions/    # bash, fish and zsh completions; fish wrapper function
man/ scripts/gen-docs.py   # manual page and its generator
patches/ patch.sh          # migrations of ~/.slurm
tests/                     # sandboxed tests
```

## On this machine

The checkout is `~/src/personal/slurmctl`. It is not installed here: this machine has no Slurm.
