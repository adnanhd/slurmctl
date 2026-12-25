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
     - Folder of the day folders and images
   * - ``keep_months``
     - 12
     - Months of images kept
   * - ``keep_logs``
     - 200000
     - Packed logs kept at most
   * - ``gpu_seconds``
     - empty
     - Seconds between GPU samples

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
     - Month or week per image
   * - ``name``
     - slurmctl-pack
     - Name of the job
   * - ``partition``
     - empty
     - Partition of the job
   * - ``time``
     - 01:00:00
     - Time limit of the job
   * - ``mem``
     - 2G
     - Memory of the job
   * - ``options``
     - ``-no-progress``
     - Options of mksquashfs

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

nodes
-----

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
     - Resources shown
   * - ``quota``
     - empty
     - File systems asked with lfs quota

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
     - Keys that may be changed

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
