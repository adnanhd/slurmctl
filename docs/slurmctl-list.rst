DESCRIPTION
===========

Prints one kind of record. Without ids, ``jobs``, ``tasks`` and ``usage`` show the jobs of the current project, and
``logs`` those of their started tasks. ``settings`` shows the queued jobs of the project.

An id or name that matches nothing is named and fails; the others are still listed. A filter that leaves nothing gives
an empty answer.

KINDS
=====

jobs
   id, state, tasks, name, partition, submitted, start, elapsed, nodes, reason, commit, command, comment

   state
      Running if any task runs, else pending, else failed
   tasks
      completed/running/pending/failed/total of an array, else ``-``
   start
      Of a pending job, the time that squeue expects
   commit
      First ten characters of the commit in the comment
   command
      Submit line from accounting, else the command from squeue
   comment
      As Slurm holds it

tasks
   id, state, start, elapsed, nodes, reason, exit, end, name, CPUs, QOS, limit

   id
      ``JOB_TASK``, or ``JOB`` for a job that is no array
   end
      ``-`` until the task ends
   CPUs
      Those granted, else those asked for
   limit
      Longest run time, as DAYS-HH:MM:SS

settings
   id, key, value

   key
      Every ``KEY=VALUE`` of ``scontrol show job``

usage
   id, state, elapsed, CPUs, CPU use, memory asked, peak memory, mean memory, read, written, network, GPUs, GPU use,
   GPU memory, flags

   CPU use
      Share of the CPU time that was used
   peak memory
      Largest of the steps of the job, in bytes
   mean memory
      Average across the tasks, in bytes
   read
      Bytes read from disk, where accounted
   written
      Bytes written to disk, where accounted
   network
      Bytes over InfiniBand or Omni-Path, where accounted
   GPU use
      Share, from GPU samples, Slurm or ``--gpu``
   flags
      See below

nodes
   node, partitions, state, free CPUs, CPUs, free GPUs, GPUs, free memory, memory, reason, GPU types, features

   state
      As sinfo prints it, such as idle, mixed or drained
   free CPUs
      0 in a state that is not in ``nodes.free_states``
   memory
      Megabytes, as free memory is
   GPU types
      ``TYPE:USED/ALL`` for each type, gpu for one without a name

partitions
   partition, availability, time limit, nodes, CPUs

   nodes
      allocated/idle/other/total
   CPUs
      allocated/idle/other/total

qos
   qos, priority, MaxWall, MaxTRESPU, MaxTRESPA, MaxJobsPU, MaxSubmitPU, GrpTRES

   qos
      Each one that your associations allow

accounts
   account, cluster

allocation
   id, limit, TRES, in use, granted, free

   id
      What the limit holds for, see below
   limit
      The Grp or Max limit, or the quota
   granted
      ``-`` for no limit
   free
      Granted less in use

logs
   id, size, modified, path

   id
      ``JOB.out`` or ``JOB_TASK.err``; one shared file is listed as out

config
   key, value, origin

   key
      A setting, or ``dirs.config``, ``dirs.data``, ``dirs.state``, ``dirs.cache``
   origin
      The file that sets it; sdmr for a cache from ``SDMR_CACHE_HOME``

A field that is not known is ``-``.

A running job's use is read with sstat, an ended one's with sacct, all steps summed. With ``--gpu`` one nvidia-smi
sample is taken on each node of a running job. Slurm counts no files; quotas are in ``allocation``.

The flags of ``usage`` are cpu-low, mem-low and gpu-low for a use below ``usage.cpu_low``, ``usage.mem_low`` or
``usage.gpu_low``. mem-spike and gpu-spike mark a peak above ``usage.spike`` times the mean. A job shorter than
``usage.min_elapsed`` seconds has none.

An id of ``allocation`` is an account, yours or one you name, or ``ACCOUNT/USER``, ``qos:QOS``, ``qos:QOS/ACCOUNT`` or
``qos:QOS/USER``. ``--users`` adds the associations and QOS limits of every user.

Its TRES are those of ``allocation.tres``, with jobs and wall time. A GrpTRESMins use counts TRES minutes since the last
reset.

A quota of ``allocation.quota`` has the id ``FILESYSTEM:GROUP``, from lfs quota. It shows bytes and files of your
group, the soft limit as quota and the hard one as limit.

``ACCOUNT/PARTITION/QOS``, for each that the partition allows, has the limit submit and the TRES jobs. It shows the jobs
in use, granted and free under the tightest job limit of the account, association, QOS and partition. Each array task
counts as a job.

The id of the cluster with the limit MaxArraySize and the TRES tasks is one more than the largest array index.

EXAMPLES
========

Show the free GPU hosts of one partition::

    slurmctl list nodes --partition gpu --state idle,mixed

Show how many more jobs may be sent::

    slurmctl list allocation | awk -F'\t' '$2 == "submit"'

Show every job of row r12::

    slurmctl list jobs --all | awk -F'\t' '$13 ~ /(^|,)row=r12(,|$)/'

SEE ALSO
========

**slurmctl**\(1), **slurmctl**\(5), **squeue**\(1), **sinfo**\(1), **sacct**\(1), **sshare**\(1)
