# slurmctl

Submit Slurm jobs with their git commit, and list and act on jobs, nodes, accounts and logs. A `list` command prints
tab-separated records, the id first; the write commands take ids as arguments or read those records on stdin, and
`-n` shows what they would do.

slurmctl keeps no record of its own. `submit` writes the commit, branch, remote and project into the job's comment,
and every command reads jobs, comments and logs from squeue, sacct, scontrol and sstat, so a job submitted with
sbatch itself is listed, resubmitted and has its logs found like any other.

A command prints its answer alone. With `-v` each step that sends, changes or cancels a job stands on stderr before it runs,
and each list stands there as the whole pipeline that makes its table. The printed line is the one that runs: pasted into a
shell it does the same. `-n` prints what would change.

## Usage

```sh
slurmctl list allocation                                  # limits, use and free job slots per partition and QOS
slurmctl list nodes --partition gpu --state idle,mixed    # hosts with free GPUs
slurmctl submit --array=0-9 run.slurm data/a.csv          # options go to sbatch, words after the script to it
slurmctl submit --gres=gpu:1 -- python run.py --rate 0.1  # a command as the whole job
slurmctl submit --comment=row=r12 -- python run.py        # a row id in the comment, after the commit
printf '%s\n' 'run --seed 1' 'run --seed 2' | slurmctl submit -p gpu   # one array, a task per line
slurmctl update 1234 ArrayTaskThrottle=4
slurmctl watch 1234 && slurmctl cat 1234                  # wait until every task has ended, then read the output
slurmctl list usage --gpu 1234                            # CPU, memory, disk, GPU use and flags
slurmctl resubmit 1234                                    # the failed tasks again
slurmctl list tasks --state pending 1234 | slurmctl cancel
```

The job lists take `--all` for every project and `--since` for older jobs. `list allocation --users` adds the other
users of each account.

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
  watch [ID...]                Wait for jobs, and print each task when its state
                               changes
  list jobs [ID...]            State, time, node, commit and command of each job
  list tasks [ID...]           State, time, node, CPUs, QOS and time limit of
                               each task
  list settings [ID...]        Everything that scontrol knows about a job
  list usage [ID...]           CPU, memory, disk and GPU that a job really used

Cluster Commands:
  list nodes [NODE...]         State, partition, features, GPU types, free CPUs,
                               GPUs and memory of each host
  list partitions              State, time limit and hosts of each queue
  list qos                     Service classes that the user may submit with
  list accounts                Budgets that the user may charge
  list allocation [ACCOUNT...] Limits and present use of accounts and disk
                               quotas

Log Commands:
  list logs [ID...]            Path, size and time of the out and err files of
                               jobs
  cat ID...                    Print the output of jobs, and follow it with -f

Setting Commands:
  list config                  Value of each key in force, and the file that
                               sets it

Options:
  --color[=WHEN]               Colour the output: always, auto or never
  -C DIR                       Run as if started in DIR
  -n, --dry-run                Print what would change, and change nothing
  -v, --verbose                Print the lines that run, on standard error
  -h, --help                   Print this help, or that of the command before it
  -V, --version                Print the version and the git commit

See the slurmctl(1) man page for details.
```
<!-- /help -->

## Install

```sh
make install                # into ~/.local; PREFIX=/opt for another prefix, DESTDIR=STAGE before each path written
make uninstall
```

The program goes to `PREFIX/share/slurmctl` with a link in `PREFIX/bin`, the man page to `PREFIX/share/man/man1`
and the bash, fish and zsh completions to their folders under `PREFIX/share`. It needs bash, awk, git and the Slurm
commands. The nodes read `lib/sampler.sh`, which samples the GPUs of a job, from the same prefix.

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
time. `docs/*.rst` is the one documentation source: `make docs` adds the commands and options of the help and writes
the pages of `man/` and `site/slurmctl/index.html` with pandoc. `make readme` writes the help above. The tests check
that all of them are current.

`make test` runs `tests/run.sh`: slurmctl against stub Slurm commands in a temporary folder (`TMPDIR`).
