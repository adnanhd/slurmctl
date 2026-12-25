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

jobs
----

The jobs that lists and resubmit take.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``since``
     - 14 days ago
     - oldest job listed without ``--since``
   * - ``active``
     - 7 states
     - states of a job that still waits
   * - ``failed``
     - 6 states
     - states that count as failed
   * - ``ended``
     - 10 states
     - states of an ended job
   * - ``resubmit``
     - failed
     - tasks of an array sent again

active holds PENDING, RUNNING, CONFIGURING, COMPLETING, SUSPENDED, REQUEUED and RESIZING.

failed holds FAILED, TIMEOUT, OUT_OF_MEMORY, NODE_FAIL, BOOT_FAIL and DEADLINE.

ended holds the failed states and COMPLETED, CANCELLED, PREEMPTED and REVOKED.

logs
----

The place and age of log files.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``dir``
     - logs
     - folder of the day folders and images
   * - ``keep_months``
     - 12
     - months of images kept
   * - ``keep_logs``
     - 200000
     - packed logs kept at most
   * - ``gpu_seconds``
     - empty
     - seconds between GPU samples

pack
----

The job that packs logs.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``period``
     - month
     - month or week per image
   * - ``name``
     - slurmctl-pack
     - name of the job
   * - ``partition``
     - empty
     - partition of the job
   * - ``time``
     - 01:00:00
     - time limit of the job
   * - ``mem``
     - 2G
     - memory of the job
   * - ``options``
     - ``-no-progress``
     - options of mksquashfs

usage
-----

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
     - memory use below it is flagged
   * - ``gpu_low``
     - 0.3
     - GPU use below it is flagged
   * - ``spike``
     - 4
     - peak over mean that is flagged
   * - ``min_elapsed``
     - 600
     - seconds before a job is flagged

nodes
-----

The states of machines.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``free_states``
     - 4 states
     - states with free resources
   * - ``states``
     - 23 states
     - states that ``--state`` accepts

free_states holds idle, mixed, completing and planned.

states holds allocated, blocked, completing, down, drained, draining, fail, failing, future, idle, inval, maint, mixed,
perfctrs, planned, power_down, powered_down, powering_down, powering_up, reboot_issued, reboot_requested, reserved and
unknown.

allocation
----------

The content of ``list allocation``.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``tres``
     - cpu,gres/gpu,mem
     - resources shown
   * - ``quota``
     - empty
     - file systems asked with lfs quota

update
------

The keys of ``update``.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``keys``
     - 27 keys
     - keys that may be changed

keys holds Account, ArrayTaskThrottle, Comment, Deadline, Dependency, ExcNodeList, Features, Gres, JobName, MailType,
MailUser, MinMemoryCPU, MinMemoryNode, Nice, NumCPUs, NumNodes, NumTasks, Partition, Priority, QOS, ReqNodeList,
Requeue, ReservationName, StartTime, TimeLimit, TimeMin and WorkDir.

A value in the file is one string, its words apart by commas without blanks.

submit.values
-------------

The sbatch options whose values are checked, each against a list kind.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``partition``
     - partitions
     - checks ``--partition``
   * - ``qos``
     - qos
     - checks ``--qos``
   * - ``account``
     - accounts
     - checks ``--account``
   * - ``nodelist``
     - nodes
     - checks ``--nodelist``
   * - ``exclude``
     - nodes
     - checks ``--exclude``

update.values
-------------

The keys of ``update`` whose values are checked, each against a list kind.

.. list-table::
   :header-rows: 1

   * - Key
     - Default
     - Effect
   * - ``Partition``
     - partitions
     - checks the partition
   * - ``QOS``
     - qos
     - checks the QOS
   * - ``Account``
     - accounts
     - checks the account
   * - ``ExcNodeList``
     - nodes
     - checks the excluded nodes
   * - ``ReqNodeList``
     - nodes
     - checks the required nodes

FILES
=====

``~/.config/slurmctl/config.toml``
   Settings of every host
``~/.local/share/slurmctl/config.toml``
   Settings of this host

EXAMPLES
========

Keep a week of jobs and sample GPUs::

    [jobs]
    since = "7 days ago"

    [logs]
    gpu_seconds = "60"

SEE ALSO
========

**slurmctl**\(1), **sdmr-glossary**\(7)
