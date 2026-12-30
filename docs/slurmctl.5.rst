NAME
====

slurmctl - settings files of slurmctl

DESCRIPTION
===========

slurmctl has its defaults built in. ``~/.config/slurmctl/config.toml`` changes them for every host, and
``~/.local/share/slurmctl/config.toml``, laid over it, for this one.

An empty value turns its feature off. An unknown key, a bad number or an unknown value of a list of kinds is an error
that names the closest spelling. ``slurmctl list config`` prints each value in force and its file.

SETTINGS
========

General
-------

These keys stand at the top of a file.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``echo``
     - never
     - Command lines: always, never, or auto for terminals
   * - ``color``
     - auto
     - Colors: always, never, or auto for terminals

A step that makes a folder, or sends, changes or cancels a job is one line of shell, and so is each call of ``list``,
``watch`` and ``cat``: the whole pipeline that makes the records or the table. echo says when these lines stand on standard
error, and ``-v`` prints them whatever it says. What the other commands ask Slurm has no line, and neither has the cache.

The printed text is the one that runs, and pasted into sh, bash or fish it does the same. A heading above it names the
step. A line that is wider than the terminal is broken before ``&&`` and ``||`` first, then before ``|`` and last between
words, and each row but the last one ends with a ``\``. ``cd`` stands before a step that runs in another folder. ``***``
stands for a password.

A line has the variables of the calling shell, and so has the job. A list has one more, ``SLURMCTL_KEEP``, the file in the
cache that takes a copy of its records.

[echo_colors]
-------------

The colors of the printed command lines, as numbers of terminal colors with semicolons between them.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``heading``
     - 1;32
     - Heading of a step
   * - ``remove``
     - 1;31
     - Heading of a step that cancels jobs
   * - ``program``
     - 1
     - Program of a command
   * - ``option``
     - 34
     - Options of a command
   * - ``operator``
     - 1;33
     - Pipes, ``&&`` and the other operators
   * - ``string``
     - 36
     - Texts in quotes
   * - ``dim``
     - 2
     - Folder of a path, end of a long hash

[jobs]
------

The jobs that lists and resubmit take.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``since``
     - 14 days ago
     - Oldest job listed without ``--since``
   * - ``active``
     - 7 states
     - States of a job that still waits
   * - ``failed``
     - 6 states
     - States that count as failed
   * - ``ended``
     - 10 states
     - States of an ended job
   * - ``resubmit``
     - failed
     - Tasks of an array sent again

active holds PENDING, RUNNING, CONFIGURING, COMPLETING, SUSPENDED, REQUEUED and RESIZING.

failed holds FAILED, TIMEOUT, OUT_OF_MEMORY, NODE_FAIL, BOOT_FAIL and DEADLINE.

ended holds the failed states and COMPLETED, CANCELLED, PREEMPTED and REVOKED.

[logs]
------

The place of log files, and the GPU samples beside them.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``dir``
     - logs
     - Folder of the day folders
   * - ``gpu_seconds``
     - 60
     - Seconds between GPU samples

[watch]
-------

The looks of ``watch``.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``seconds``
     - 60
     - Seconds between two looks

[usage]
-------

The flags of ``list usage``.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``cpu_low``
     - 0.5
     - CPU use below it is flagged
   * - ``mem_low``
     - 0.25
     - Memory use below it is flagged
   * - ``gpu_low``
     - 0.3
     - GPU use below it is flagged
   * - ``spike``
     - 4
     - Peak over mean that is flagged
   * - ``min_elapsed``
     - 600
     - Seconds before a job is flagged

[nodes]
-------

The states of hosts.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``free_states``
     - 4 states
     - States with free resources
   * - ``states``
     - 23 states
     - States that ``--state`` accepts

free_states holds idle, mixed, completing and planned.

states holds allocated, blocked, completing, down, drained, draining, fail, failing, future, idle, inval, maint, mixed,
perfctrs, planned, power_down, powered_down, powering_down, powering_up, reboot_issued, reboot_requested, reserved and
unknown.

[allocation]
------------

The content of ``list allocation``.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``tres``
     - cpu,gres/gpu,mem
     - Resources shown
   * - ``quota``
     - empty
     - File systems asked with lfs quota

[update]
--------

The keys of ``update``.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``keys``
     - 27 keys
     - Keys that may be changed

keys holds Account, ArrayTaskThrottle, Comment, Deadline, Dependency, ExcNodeList, Features, Gres, JobName, MailType,
MailUser, MinMemoryCPU, MinMemoryNode, Nice, NumCPUs, NumNodes, NumTasks, Partition, Priority, QOS, ReqNodeList,
Requeue, ReservationName, StartTime, TimeLimit, TimeMin and WorkDir.

A value in the file is one string, its words apart by commas without blanks.

[submit.values]
---------------

The sbatch options whose values are checked, each against a list kind.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``partition``
     - partitions
     - Checks ``--partition``
   * - ``qos``
     - qos
     - Checks ``--qos``
   * - ``account``
     - accounts
     - Checks ``--account``
   * - ``nodelist``
     - nodes
     - Checks ``--nodelist``
   * - ``exclude``
     - nodes
     - Checks ``--exclude``

[update.values]
---------------

The keys of ``update`` whose values are checked, each against a list kind.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``Partition``
     - partitions
     - Checks the partition
   * - ``QOS``
     - qos
     - Checks the QOS
   * - ``Account``
     - accounts
     - Checks the account
   * - ``ExcNodeList``
     - nodes
     - Checks the excluded nodes
   * - ``ReqNodeList``
     - nodes
     - Checks the required nodes

**list config** also prints the four folders in use, as ``dirs.config``, ``dirs.data``, ``dirs.state`` and
``dirs.cache``.

FILES
=====

``~/.config/slurmctl/config.toml``
   Settings of every host
``~/.local/share/slurmctl/config.toml``
   Settings of this host

EXAMPLES
========

List a week of jobs, sample GPUs often::

    [jobs]
    since = "7 days ago"

    [logs]
    gpu_seconds = 10

SEE ALSO
========

**slurmctl**\(1), **sdmr-glossary**\(7)
