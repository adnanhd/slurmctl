:date: 2026-12-25

DESCRIPTION
===========

slurmctl sends jobs to Slurm with sbatch and notes the git commit, branch and remote of the current folder in the comment
of each job. It lists jobs, nodes, limits and logs, and it cancels, sends again and changes jobs.

It reads squeue, sacct, scontrol and sstat and keeps no record of its own, so it also finds jobs sent with plain sbatch.
It writes the output of each job to a folder of the day, and ``pack logs`` folds these folders into images.

The project of a command is the top folder of the git repository around the current folder, else that folder. A list of
jobs shows the jobs of this project.

The lists print records that the commands ``cancel``, ``resubmit``, ``update``, ``cat`` and ``pack logs`` read back.

Each list keeps its last answer in the cache. Shell completion reads only these files and runs no Slurm command, so it
offers what a list has already printed.

A misspelt command, option, setting, state or partition is an error that names the closest spelling. So is a QOS,
account or node that Slurm does not list.

Runs at the same time end as if they had run one after another. A run that has to wait for another one says so.

TERMS
=====

``job``
   The number that a scheduler or a host gives an execution
``record``
   One line of a list or a file
``image``
   A folder packed into one file that can be mounted

OUTPUT
======

.. shared: input

.. shared: output

On a terminal the states have colors. Times are local, as YYYY-MM-DD HH:MM.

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

``NO_COLOR`` turns colors off.

FILES
=====

``~/.config/slurmctl/config.toml``
   Settings of every host
``~/.local/share/slurmctl/config.toml``
   Settings of this host
``logs/YYYY-MM-DD/``
   Output of the jobs sent on that day
``logs/YYYY-MM.sqfs``
   Packed logs of one month
``logs/YYYY-Www.sqfs``
   Packed logs of one ISO week
``logs/.lock``
   Held while logs are packed
``logs/.days.lock``
   Held while a job is sent
``~/.cache/slurmctl/KIND.tsv``
   Last answer of one list
``~/.cache/slurmctl/options.tsv``
   Options of sbatch, for completion

The folder ``logs`` is the one that the setting ``logs.dir`` names.

EXAMPLES
========

Send a script as ten tasks::

    slurmctl submit --array=0-9 -p gpu run.slurm data/a.csv

Send one command without a script::

    slurmctl submit --gres=gpu:1 --time=2:00:00 -- python run.py --rate 0.1

Preview what would be sent again::

    slurmctl list jobs --state failed | slurmctl resubmit -n

Cancel the waiting tasks of a job::

    slurmctl list tasks --state pending 1234 | slurmctl cancel

Pack the remaining plain logs by week::

    slurmctl list logs --plain | slurmctl pack logs --period week

SEE ALSO
========

**slurmctl-submit**\(1), **slurmctl-cancel**\(1), **slurmctl-resubmit**\(1), **slurmctl-update**\(1),
**slurmctl-list**\(1), **slurmctl-cat**\(1), **slurmctl-pack**\(1), **slurmctl**\(5), **sdmr-glossary**\(7),
**sbatch**\(1), **scancel**\(1), **scontrol**\(1), **squeue**\(1), **sacct**\(1), **sstat**\(1), **sinfo**\(1),
**sshare**\(1), **mksquashfs**\(1), **unsquashfs**\(1)
