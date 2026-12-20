# slurmctl

Submit Slurm jobs with their git commit, and list and act on jobs, nodes, accounts and logs. A `list` command prints
tab-separated records, the id first; the write commands take ids as arguments or read those records on stdin, and
`-n` shows what they would do.

slurmctl keeps no record of its own. `submit` writes the commit, branch, remote and project into the job's comment,
and every command reads jobs, comments and logs from squeue, sacct, scontrol and sstat, so a job submitted with
sbatch itself is listed, resubmitted and has its logs found like any other. `pack logs` folds only the day folders
under `logs.dir`; a log in a project folder stays where the job wrote it.

## Usage

```sh
slurmctl submit --array=0-9 run.slurm data/a.csv          # options go to sbatch, words after the script to it
slurmctl submit --gres=gpu:1 -- python run.py --rate 0.1  # a command as the whole job
slurmctl submit --comment=row=r12 -- python run.py        # a row id in the comment, after the commit
printf '%s\n' 'run --seed 1' 'run --seed 2' | slurmctl submit -p gpu   # one array, a task per line
slurmctl list allocation                                  # limits, use and free job slots per partition and QOS
slurmctl list tasks --state pending 1234 | slurmctl cancel
slurmctl update 1234 ArrayTaskThrottle=4
slurmctl list usage --gpu 1234                            # CPU, memory, disk, GPU use and flags
slurmctl list logs --plain | slurmctl pack logs           # the day folders' logs of ended jobs into month images
```

## Commands

<!-- help -->
```
slurmctl [OPTION...] COMMAND ...

Submit Slurm jobs with their git commit, and list and act on jobs, nodes, accounts and logs.

Job Commands:
  submit [OPTION...] SCRIPT [ARG...]      Submit SCRIPT with sbatch, its commit in the job's comment
  submit [OPTION...] -- CMD [ARG...]      Submit CMD as the whole job
  submit [OPTION...] < LINES              Submit the command lines on stdin, several as one array
  cancel [-n] [ID...]                     Cancel jobs or array tasks
  resubmit [-n] [ID...]                   Submit the failed tasks of jobs again
  update [-n] [ID... KEY=VALUE...]        Change settings of queued or running jobs

Job List Commands:
  list jobs [--all] [--state STATE] [--since DATE] [ID...]
                                          Jobs with state, tasks, time, place, commit, command and comment
  list tasks [--state STATE] [ID...]      The array tasks of jobs
  list settings [ID...]                   Every setting scontrol shows for jobs
  list usage [--gpu] [ID...]              CPU, memory, disk, network and GPU use of jobs, with flags

Cluster Commands:
  list nodes [--partition PART] [--state NODESTATE] [NODE...]
                                          Nodes with state, partition, free CPUs, GPUs and memory
  list partitions                         Partitions with state, time limit and nodes
  list qos                                QOS the user may submit with
  list accounts                           Accounts the user may charge
  list allocation [--users] [ACCOUNT...]  Limits of accounts and quotas, and what is in use

Log Commands:
  list logs [--all] [--since DATE] [--plain] [ID...]
                                          The out and err files of jobs, plain or packed
  cat [-f] ID...                          Print the logs of jobs, tasks or streams
  pack logs [-n] [--period PERIOD] [ID...]
                                          Fold the logs of ended jobs into an image per week or month

Setting Commands:
  list config                             Every setting with its origin

Options:
  -h --help                               Show this help
  -V --version                            Show the version
  -n --dry-run                            Print what a write would do; write nothing
  -C DIR                                  Run in DIR
     --all                                Jobs of every project, not only this one
     --state=STATE                        Only records in STATE; several are comma-separated
     --since=DATE                         Only jobs submitted at or after DATE
     --gpu                                Also sample the GPUs of running jobs with nvidia-smi
     --partition=PART                     Only nodes of PART
     --users                              Also each user's use of the accounts
     --plain                              Only logs not packed yet
     --period=PERIOD                      week or month, the span of an image; else pack.period
  -f --follow                             Follow the log of a running job

See the slurmctl(1) man page for details.
```
<!-- /help -->

## Install

```sh
make install                # into ~/.local; PREFIX=/opt for another prefix
make uninstall
```

The program goes to `PREFIX/share/slurmctl` with a link in `PREFIX/bin`, the man page to `PREFIX/share/man/man1`
and the bash, fish and zsh completions to their folders under `PREFIX/share`. It needs bash, awk, git and the Slurm
commands; packing logs needs `mksquashfs` and `unsquashfs` where the packer job runs and where logs are read.

## Configuration

No settings file is needed. `~/.config/slurmctl/config.toml` changes keys for every machine and
`~/.local/share/slurmctl/config.toml` for this one, each over the shipped `lib/defaults.toml`; the format is `[section]`
headers and `key = value` lines. `slurmctl list config` prints every setting with the file it came from.
`SLURMCTL_CONFIG_DIR`, `SLURMCTL_DATA_DIR`, `SLURMCTL_STATE_DIR` and `SLURMCTL_CACHE_DIR` move the folders.

## Exit status

- `0`: success, also when there was nothing to do.
- `1`: a Slurm command failed, an id, name or file matched nothing, or a write did not take effect for every input.
- `2`: a usage error, such as an unknown command, kind, option, setting or key, a value that does not exist, or a
  missing value.

## Development

`lib/spec.tsv` lists every command and option. The help, the option parsing and the completions read it at run
time. `docs/slurmctl.rst` is the one documentation source: `make docs` fills its commands, options and settings from
the spec and from `lib/defaults.toml`, then writes `man/slurmctl.1` and `site/slurmctl/index.html` from it with
pandoc. `make readme` writes the help above. The tests check that all of them are current.

`make test` runs `tests/run.sh`: slurmctl against stub Slurm commands in a temporary folder (`TMPDIR`).
