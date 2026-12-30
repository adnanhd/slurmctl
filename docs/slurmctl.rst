:date: 2026-12-26

DESCRIPTION
===========

slurmctl sends jobs to Slurm with sbatch and notes the git commit, branch and remote of the current folder in the comment
of each job. It lists jobs, nodes, limits and logs, waits for jobs, and it cancels, sends again and changes them.

It reads squeue, sacct, scontrol and sstat and keeps no record of its own, so it also finds jobs sent with plain sbatch.
It writes the output of each job to a folder of the day.

A command prints its records and its errors, and nothing else. With ``-v`` each step that makes a folder, or sends, changes
or cancels a job stands on standard error before it runs, and so does each call of a list. The printed line is the one that
runs, and pasted into a shell it does the same, see echo in **slurmctl**\ (5).

``-n`` prints what would change, and with ``-v`` the lines that would run too.

An id is a job, or ``JOB_TASK`` for one task of an array. The number that a task has in ``SLURM_JOB_ID`` and ``%j`` names
that task too.

The project of a command is the top folder of the git repository around the current folder, else that folder. A list of
jobs shows the jobs of this project.

The lists print records that the commands ``cancel``, ``resubmit``, ``update``, ``watch`` and ``cat`` read back.

Each list keeps its last answer in the cache. Shell completion reads only these files and runs no Slurm command, so it
offers what a list has already printed.

A misspelt command, option, setting, state or partition is an error that names the closest spelling. So is a QOS,
account or node that Slurm does not list.

TERMS
=====

``job``
   The number that a scheduler or a host gives an execution
``record``
   One line of a list or a file

OUTPUT
======

.. shared: input

.. shared: output

On a terminal the states have colors. ``--color`` without WHEN is always; without the option the setting ``color`` holds.

Times are local, as YYYY-MM-DD HH:MM.

EXIT STATUS
===========

.. shared: exit-status

ENVIRONMENT
===========

.. list-table::
   :header-rows: 1

   * - Variable
     - Folder
     - Default
   * - ``SLURMCTL_CONFIG_DIR``
     - settings of every host
     - ``$XDG_CONFIG_HOME/slurmctl``
   * - ``SLURMCTL_DATA_DIR``
     - settings of this host
     - ``$XDG_DATA_HOME/slurmctl``
   * - ``SLURMCTL_STATE_DIR``
     - state
     - ``$XDG_STATE_HOME/slurmctl``
   * - ``SLURMCTL_CACHE_DIR``
     - cache
     - ``$XDG_CACHE_HOME/slurmctl``

An XDG variable that is not set has its XDG default. An absolute ``SDMR_CACHE_HOME`` puts the cache in
``$SDMR_CACHE_HOME/slurmctl``, before ``XDG_CACHE_HOME``. A relative one is ignored.

``NO_COLOR`` turns colors off where ``color`` is auto.

FILES
=====

``~/.config/slurmctl/config.toml``
   Settings of every host
``~/.local/share/slurmctl/config.toml``
   Settings of this host
``logs/YYYY-MM-DD/``
   Output of the jobs sent on that day
``~/.local/share/slurmctl/lib/``
   Programs that make the records of the lists
``~/.cache/slurmctl/KIND.tsv``
   Last answer of one list
``~/.cache/slurmctl/options.tsv``
   Options of sbatch, for completion

The folder ``logs`` is the one that the setting ``logs.dir`` names.

EXAMPLES
========

Show the hosts with free GPUs::

    slurmctl list nodes --partition gpu --state idle,mixed

Send a script as ten tasks::

    slurmctl submit --array=0-9 -p gpu run.slurm data/a.csv

Wait until all of them have ended::

    slurmctl watch 1234

Read the errors of one task::

    slurmctl cat 1234_7.err

Show the CPUs, memory and GPUs used::

    slurmctl list usage 1234

Send the failed tasks again::

    slurmctl resubmit 1234

SEE ALSO
========

**slurmctl-submit**\(1), **slurmctl-cancel**\(1), **slurmctl-resubmit**\(1), **slurmctl-update**\(1),
**slurmctl-watch**\(1), **slurmctl-list**\(1), **slurmctl-cat**\(1), **slurmctl**\(5), **sdmr-glossary**\(7),
**sbatch**\(1), **scancel**\(1), **scontrol**\(1), **squeue**\(1), **sacct**\(1), **sstat**\(1), **sinfo**\(1),
**sshare**\(1)
