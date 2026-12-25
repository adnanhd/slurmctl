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
slurmctl [OPTION...] COMMAND [ARG...]

Submit Slurm jobs with their git commit, and follow jobs, nodes and logs.

Job Commands:
  submit SCRIPT [ARG...]       Send a script to sbatch and note its git commit
                               in the comment
  submit -- CMD [ARG...]       Send one command as the whole job, without a
                               script
  submit < LINES               Send each command line on stdin as one task of an
                               array
  cancel [ID...]               Stop queued or running jobs, or single tasks of
                               an array
  resubmit [ID...]             Send jobs again; of an array only the tasks that
                               failed
  update [ID... KEY=VALUE...]  Change the time limit, partition or other
                               settings of a job
  list jobs [ID...]            State, time, node, commit and command of each job
  list tasks [ID...]           State, time and node of each task of an array
  list settings [ID...]        Everything that scontrol knows about a job
  list usage [ID...]           CPU, memory, disk and GPU that a job really used

Cluster Commands:
  list nodes [NODE...]         State, partition and free CPUs, GPUs and memory
                               of each machine
  list partitions              State, time limit and machines of each queue
  list qos                     Service classes that the user may submit with
  list accounts                Budgets that the user may charge
  list allocation [ACCOUNT...] Limits and present use of accounts and disk
                               quotas

Log Commands:
  list logs [ID...]            Paths of the out and err files of jobs, plain or
                               packed
  cat ID...                    Print the output of jobs, and follow it with -f
  pack logs [ID...]            Fold the output of ended jobs into one image per
                               week or month

Setting Commands:
  list config                  Value of each key in force, and the file that
                               sets it

Options:
  -C DIR                       Run as if started in DIR
  -n, --dry-run                Print what would change, and change nothing
  -h, --help                   Print this help, or that of the command before it
  -V, --version                Print the version and the git commit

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

No settings file is needed. `~/.config/slurmctl/config.toml` changes keys for every host and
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
