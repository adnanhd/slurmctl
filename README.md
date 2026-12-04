# slurmctl

Submit Slurm jobs with their git commit, and list and act on jobs, nodes, accounts and logs. A `list` command prints
tab-separated records, the id first; the write commands take ids as arguments or read those records on stdin, and
`-n` shows what they would do.

```sh
slurmctl submit --array=0-9 run.slurm data/a.csv          # options go to sbatch, words after the script to it
slurmctl submit --gres=gpu:1 -- python train.py --lr 0.1  # a command as the whole job
printf '%s\n' 'train --seed 1' 'train --seed 2' | slurmctl submit -p gpu   # one array, a task per line
slurmctl list allocation                                  # limits, use and free job slots per partition and QOS
slurmctl list tasks --state pending 1234 | slurmctl cancel
slurmctl update job 1234 ArrayTaskThrottle=4
slurmctl list usage --gpu 1234                            # CPU, memory, disk, GPU use and flags
slurmctl list logs --plain | slurmctl pack logs           # ended jobs' logs into month images, as a job
```

<!-- help -->
```
slurmctl [OPTION...] COMMAND ...

Submit Slurm jobs with their git commit, and list and act on jobs, nodes, accounts and logs.

Job Commands:
  submit [OPTION...] SCRIPT [ARG...]      Submit SCRIPT with sbatch and record it
  submit [OPTION...] -- CMD [ARG...]      Submit CMD as the whole job
  submit [OPTION...] < LINES              Submit the command lines on stdin, several as one array
  cancel [-n] [ID...]                     Cancel jobs or array tasks
  resubmit [-n] [ID...]                   Submit the failed tasks of jobs again
  update job [-n] [ID... KEY=VALUE...]    Change settings of a queued or running job
  add jobs [-n]                           Add the job records on stdin to the record file

Job List Commands:
  list jobs [--all] [--state STATE] [--since DATE] [ID...]
                                          Jobs with state, tasks, time, place, commit and command
  list tasks [--state STATE] [ID...]      The array tasks of jobs
  list settings [ID...]                   Every setting scontrol shows for jobs
  list usage [--gpu] [ID...]              CPU, memory, disk, network and GPU use of jobs, with flags
  list history                            The jobs the older history files hold

Cluster Commands:
  list nodes [--partition PART] [--state NODESTATE] [NODE...]
                                          Nodes with state, partition, free CPUs, GPUs and memory
  list partitions                         Partitions with state, time limit and nodes
  list qos                                QOS the user may submit with
  list accounts                           Accounts the user may charge
  list allocation [--users] [ACCOUNT...]  Limits of accounts and quotas, and what is in use

Log Commands:
  list logs [--plain] [ID...]             Logs of jobs, plain or packed
  cat [-f] ID...                          Print the logs of jobs, tasks or streams
  pack logs [-n] [ID...]                  Fold the logs of ended jobs into month images
  list leftovers                          Files the older log layout left behind
  remove leftovers [-n] [PATH...]         Remove leftover files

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

## Sources

`lib/spec.tsv` lists every command and option. The help, the option parsing and the completions read it at run
time, and `make man` and `make readme` write the man page and the help above from it and from the settings in
`lib/defaults.toml`; the tests check that both are current.

`make test` runs `tests/run.sh`: slurmctl against stub Slurm commands in a temporary folder (`TMPDIR`).
