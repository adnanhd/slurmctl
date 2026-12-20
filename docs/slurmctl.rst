:title: slurmctl
:section: 1
:footer: slurmctl
:header: User Commands

.. |lq| unicode:: U+201C
.. |rq| unicode:: U+201D

.. COMMANDS, OPTIONS and SETTINGS between the @generated and @end lines: make docs writes them from lib/spec.tsv and
   lib/defaults.toml

NAME
====

slurmctl - submit Slurm jobs with their git commit, and list and act on jobs, nodes, accounts and logs

SYNOPSIS
========

**slurmctl** [*OPTION*...] *COMMAND* ...

DESCRIPTION
===========

**slurmctl** submits jobs with **sbatch**, the git commit, branch and remote of the folder it was submitted from in
the job's comment, and lists jobs, tasks, nodes, partitions, accounts and logs as records that its write commands read
back. It keeps no record of its own: it reads every job from **squeue**, **sacct**, **scontrol** and **sstat**, so
that a job submitted with **sbatch** itself is listed, resubmitted and has its logs found like one it submitted.

A **list** command prints records on standard output, one per line, fields separated by tabs, the id first. On a
terminal the records are aligned under a header and their states are colored; piped, they are plain tab-separated
lines without a header, and an empty answer prints nothing.

Backslash, tab, newline, carriage return and other control
bytes in a field are written as **\\\\**, **\\t**, **\\n**, **\\r** and **\\x**\ *NN*. Messages go to standard error.

A write command (**cancel**, **resubmit**, **update**, **pack logs**) acts on the ids given as arguments, or, given
none, on the first field of each record on standard input; with neither it does nothing. It prints the records it
acted on: **cancel** the ids it passed to **scancel**, **resubmit** the new job ids, **update** the settings it
changed, **pack logs** each log and its image. With **-n** it prints what it would do and changes nothing.

Runs at once end as the same runs one after another. A submit holds the lock of the day folders from making its folder
until its job is queued; a run that must wait for another says so on standard error, as **slurmctl: waiting for**
*PATH*. options.tsv and the images of the logs are replaced whole, so that a reader sees each before or after a
change, and a log or file that another run moves or removes while a command reads is read where it went or left out.

**resubmit** *ID* submits a job again from its working folder with the words of the submit line accounting keeps: its
options but **--parsable**, **--array**, **--chdir** and the logs of a day folder, its comment but the items
**submit** writes, and its script and arguments or its job text; for an array job it sets **--array** to the tasks in
the states of **jobs.resubmit**, and *ID*\ \_\ *TASK* submits that task.

Slurm keeps a submit line as its words joined
by spaces: the job text of **--wrap**, of **--** *CMD* and of lines comes back whole, a value before it comes back
with its words joined by single spaces, and one with a blank before a script does not come back. A job accounting
lacks cannot be resubmitted. Times in records are *YYYY-MM-DD HH:MM* in local time.

The project of a command is the git top level of the current folder, or the current folder outside a repository;
**-C** *DIR* runs the command in *DIR*. The project of a job is the **project** item of its comment, else its working
folder and the project it is in.

Each **list** *KIND* keeps the records it printed in the cache folder as *KIND*.tsv, **list nodes** only when it lists
every node, and **submit** keeps the options of **sbatch --help** there as options.tsv. Tab completion reads only
these files and runs no Slurm command: it offers the ids of the last **list jobs**, the partitions, nodes, QOS and
accounts of the last lists of those kinds, and nothing that no list has printed yet.

A typo is an error that names the input and the closest valid spelling. A setting of the user that the defaults lack,
an unknown command, kind or option, a value of **--state** or **--partition** that does not exist, a partition, QOS,
account or node in the options of **submit** or a value of **update** that the lists of those kinds lack (see
**submit.values** and **update.values**), and a *KEY* of **update** outside **update.keys** exit with status 2 before
anything is done.

The lists are read from the cache; a value the cache lacks runs the list once more before it counts
as wrong. An id or name argument that matches nothing (a job the queue and accounting lack, a node, an account, a log)
exits with status 1 while the other arguments still act; a filter that leaves nothing is an empty answer.

Submitting
----------

**submit** passes every option to **sbatch**, before or after *SCRIPT*, and the words after *SCRIPT* to the script;
after *SCRIPT*, **--** ends the options. Given **--** before any script, it submits *CMD* [*ARG*...] as the whole job,
each word quoted for **sh**. Given neither, it reads command lines for **sh** on standard input: one line is a job
that runs it, several lines are one array, **--array=0-**\ *N-1*, whose task *I* runs line *I*\ +1; the job is named
after the first command, and **update** *ID* **ArrayTaskThrottle=**\ *N* limits the tasks that run at once.

Without a script, **--** or lines it submits nothing. Its own options are **--dry-run**, which prints the sbatch command and
submits nothing, and the global **-n** before the command; **-n** after it is the sbatch option. The options of
sbatch, among them **--input** *FILE* for the job's standard input and **--wait**, come from **sbatch --help**.

Unless the options or the script's **#SBATCH** lines name an output or error file, the job writes *<job>.out* and
*<job>.err*, or *<job>\_<task>.out* and *<job>\_<task>.err* for an array, into the subfolder of **logs.dir** named for
the day of submission. When **logs.gpu_seconds** is set, a **--** job also appends a GPU sample to *<job>.gpu.tsv*
beside them, each task of an array to *<job>\_<task>.gpu.tsv*. A job named for its command has each blank of the
command's name as **\_**. **submit** prints the job id.

Comment
-------

The comment of a job **submit** sends holds the items **commit**, **branch**, **remote** (of **origin**) and
**project** of the folder it was submitted from, those git knows, then the items of **--comment** on the command line
or else in the script's **#SBATCH** lines, such as a row or run id; an item of the user replaces the one of **submit**
with its key. Items are *KEY*\ =\ *VALUE* or text, separated by commas; in an item, a blank, a control byte, a comma
and a **%** that starts no **%**\ *XX* are written **%**\ *XX*, the byte in hexadecimal. Accounting keeps the comment
where **AccountingStoreFlags** holds **job_comment**; elsewhere **slurmctl** reads it from the **--comment** word of
the submit line, which accounting always keeps.

Logs
----

**list logs**, **cat** and **pack logs** find the out and err of a job where Slurm says they are: for a job of the
queue, the patterns **squeue** holds; for an ended one, those accounting holds from Slurm 23.11 on, else the
**--output** and **--error** of its submit line, then of the **#SBATCH** lines of its script, else Slurm's
*slurm-%j.out*, or *slurm-%A\_%a.out* for an array; the err is the out when the job names no err. The specifiers
**%j**, **%A**, **%a**, **%b**, **%x**, **%u**, **%N** (the first node) and **%%** are filled in, and a file name with
another one matches what Slurm wrote in its place. A pending job has no logs yet.

**pack logs** folds the files of the day folders of **logs.dir** named for its jobs, their logs and GPU samples, into
one squashfs image per month, *<YYYY-MM>.sqfs* in **logs.dir**, or per ISO week, *<YYYY>-W<WW>.sqfs*, with **--period
week** or **pack.period**: each file into the image of its day folder, as *DAY*/*NAME*, or *DAY*\ \_\ *N*/*NAME* for a
day folder packed into the image once more; then it removes the files it packed.

A log outside the day folders, such
as one in a project folder, stays as it is, and a job whose plain logs are all there is left out without an error. A
job of the queue keeps its files.

Outside a Slurm job it submits a job named **pack.name** with
**--dependency=singleton** that runs **pack logs** with the period and the job ids of its input, so that one packer at
a time writes the images and none runs on a login node; inside the job it holds a lock in **logs.dir** while it
appends to a copy of each image, which then takes the image's place, and then deletes the oldest whole images beyond
**logs.keep_months** months or **logs.keep_logs** logs.

An emptied day folder goes unless it is today, or a job in the
queue was submitted that day or logs into it. **cat** prints plain logs and extracts packed ones with **unsquashfs**.

COMMANDS
========

.. @generated commands

Job Commands
------------

**slurmctl submit** [*OPTION...*] *SCRIPT* [*ARG...*]
   Submit SCRIPT with sbatch, its commit in the job's comment

**slurmctl submit** [*OPTION...*] -- *CMD* [*ARG...*]
   Submit CMD as the whole job

**slurmctl submit** [*OPTION...*] < *LINES*
   Submit the command lines on stdin, several as one array

**slurmctl cancel** [**-n**] [*ID...*]
   Cancel jobs or array tasks

**slurmctl resubmit** [**-n**] [*ID...*]
   Submit the failed tasks of jobs again

**slurmctl update** [**-n**] [*ID...* *KEY*\ =\ *VALUE...*]
   Change settings of queued or running jobs

Job List Commands
-----------------

**slurmctl list jobs** [**--all**] [**--state** *STATE*] [**--since** *DATE*] [*ID...*]
   Jobs with state, tasks, time, place, commit, command and comment

**slurmctl list tasks** [**--state** *STATE*] [*ID...*]
   The array tasks of jobs

**slurmctl list settings** [*ID...*]
   Every setting scontrol shows for jobs

**slurmctl list usage** [**--gpu**] [*ID...*]
   CPU, memory, disk, network and GPU use of jobs, with flags

Cluster Commands
----------------

**slurmctl list nodes** [**--partition** *PART*] [**--state** *NODESTATE*] [*NODE...*]
   Nodes with state, partition, free CPUs, GPUs and memory

**slurmctl list partitions**
   Partitions with state, time limit and nodes

**slurmctl list qos**
   QOS the user may submit with

**slurmctl list accounts**
   Accounts the user may charge

**slurmctl list allocation** [**--users**] [*ACCOUNT...*]
   Limits of accounts and quotas, and what is in use

Log Commands
------------

**slurmctl list logs** [**--all**] [**--since** *DATE*] [**--plain**] [*ID...*]
   The out and err files of jobs, plain or packed

**slurmctl cat** [**-f**] *ID...*
   Print the logs of jobs, tasks or streams

**slurmctl pack logs** [**-n**] [**--period** *PERIOD*] [*ID...*]
   Fold the logs of ended jobs into an image per week or month

Setting Commands
----------------

**slurmctl list config**
   Every setting with its origin

.. @end commands

OPTIONS
=======

.. @generated options

**-h**, **--help**
   Show this help

**-V**, **--version**
   Show the version

**-n**, **--dry-run**
   Print what a write would do; write nothing

**-C** *DIR*
   Run in DIR

**--all**
   Jobs of every project, not only this one

**--state** *STATE*
   Only records in STATE; several are comma-separated

**--since** *DATE*
   Only jobs submitted at or after DATE

**--gpu**
   Also sample the GPUs of running jobs with nvidia-smi

**--partition** *PART*
   Only nodes of PART

**--users**
   Also each user's use of the accounts

**--plain**
   Only logs not packed yet

**--period** *PERIOD*
   week or month, the span of an image; else pack.period

**-f**, **--follow**
   Follow the log of a running job

.. @end options

RECORDS
=======

**list jobs**
   id, state, tasks (completed/running/pending/failed/total of an array, **-** for a single job), name, partition,
   submitted, start, elapsed time, nodes, pending reason, commit (ten characters of the **commit** item of the
   comment), command (the submit line accounting keeps, else the command **squeue** holds), comment (as Slurm holds
   it). The start is the time a job started, or for a pending job the time **squeue** expects it to start, the
   earliest of its tasks; **-** when unknown. An array job is running while a task runs, pending while one waits, and
   else failed when one failed.

   Without ids, the jobs of the project that the queue holds or that accounting holds
   since **--since** or **jobs.since**; with **--all**, those of every project.

**list tasks**
   id (*JOB*\ \_\ *TASK*, or *JOB* for a single job), state, start, elapsed time, nodes, pending reason, exit code,
   end (- until the task ends); start and end to the minute.

**list settings**
   id, key, value, for every *KEY*\ =\ *VALUE* of **scontrol show job**. **update** takes *ID*... *KEY*\ =\ *VALUE*... as
   arguments, or reads these records; a key matches **update.keys** case aside, a key outside it is an error, except
   in records a key that **list settings** shows, which it skips; it leaves out values that mean what the job has (a
   time limit in minutes or as **scontrol** shows it, memory with or without a unit), and prints the records it
   changed. When **scontrol update** fails, it reads the job again and prints the settings that took effect; it fails
   when one did not.

**list usage**
   id (*JOB* or *JOB*\ \_\ *TASK*), state, elapsed time, CPUs, CPU use (the share of the CPUs' time the job used),
   requested memory, peak memory, average memory, disk read, disk written, network, GPUs, GPU use (a share), GPU
   memory, flags; sizes in bytes, **-** where nothing is known. Without ids, the jobs of the project that accounting
   holds since **jobs.since**. Running jobs are read with **sstat**, ended ones with **sacct**, all steps summed.

   Memory is the largest of a job's steps as Slurm reports it, the average across its tasks; disk is the **fs/disk**
   TRES and network the **ic/ofed** TRES, where the cluster accounts them. GPU use comes from the job's GPU samples,
   from the **gres/gpuutil** and **gres/gpumem** TRES where they are accounted, or with **--gpu** from one sample of
   **srun --overlap --jobid** *ID* **nvidia-smi** on each node of a running job.

   The flags are **cpu-low**,
   **mem-low** and **gpu-low** below **usage.cpu_low**, **usage.mem_low** (of the requested memory) and
   **usage.gpu_low**, and **mem-spike** and **gpu-spike** when the peak exceeds **usage.spike** times the average; a
   job that has run less than **usage.min_elapsed** seconds gets none. Slurm keeps no count of the files a job
   creates; the quota of the filesystem is in **list allocation**.

**list nodes**
   node, partitions (comma-separated), state as **sinfo** prints it (idle, mixed, allocated, drained, draining, down,
   reserved and the others, with their suffixes), free CPUs, CPUs, free GPUs, GPUs, free memory, memory (megabytes),
   reason. Free resources of a node outside **nodes.free_states** are 0. **--state** keeps the nodes whose state
   starts with one of its names, so **drain** keeps drained and draining nodes.

**list partitions**
   partition, availability, time limit, nodes allocated/idle/other/total, CPUs allocated/idle/other/total.

**list qos**
   QOS, priority, MaxWall, MaxTRESPU, MaxTRESPA, MaxJobsPU, MaxSubmitPU, GrpTRES, for each QOS of the user's
   associations.

**list accounts**
   account, cluster, for each of the user's associations.

**list allocation**
   id, limit, TRES, in use, granted (**-** when there is no limit), free (granted less in use), for each **Grp** and
   **Max** limit as **scontrol show assoc_mgr** reports it, of the TRES in **allocation.tres** and of jobs and wall
   time.

   The ids are the account (the user's accounts, or *ACCOUNT*...), *ACCOUNT*/*USER* for the user's association,
   **qos:**\ *QOS* for the limits of a QOS of these associations, and **qos:**\ *QOS*/*ACCOUNT* and
   **qos:**\ *QOS*/*USER* for its limits per account and per user.

   The use of **GrpTRESMins** is the TRES-minutes used
   since the last reset of the account's usage. With **--users**, the associations and QOS limits of every user of the
   accounts. For each filesystem of **allocation.quota**, the id *FILESYSTEM*:*GROUP* has the bytes and files of the
   user's group as **lfs quota** reports them, with the soft limit as **quota** and the hard one as **limit**.

   For
   each account, partition and QOS the user may submit to, as the partition's AllowAccounts, DenyAccounts, AllowQos,
   DenyQos and AllowGroups permit, the id *ACCOUNT*/*PARTITION*/*QOS* has the limit **submit** of TRES **jobs**: the
   jobs in use, granted and free under the tightest of GrpSubmitJobs and MaxSubmitJobs of the account and the user's
   association and GrpSubmitJobs, MaxSubmitJobsPA and MaxSubmitJobsPU of the QOS and the partition's QOS, counted as
   Slurm counts them, each array task as a job. The id *CLUSTER* has the limit **MaxArraySize**, one more than the
   largest array index the cluster takes.

**list logs**
   id (*JOB*.out, *JOB*\ \_\ *TASK*.err: the task and the stream), plain or packed, size, modified, path (for a packed
   log *IMAGE*:*ENTRY*); a file the out and err share once, as the out. Without ids, the logs of the started tasks of
   the jobs **list jobs** selects by **--all** and **--since**. **cat** *ID* also prints a file of the day folders or
   images named for *ID*, such as *<job>.gpu.tsv*.

**list config**
   key, value, origin.

SETTINGS
========

.. @generated settings

**jobs.since**
   How far back the lists of jobs, tasks, usage and logs look without --since or ids, as date(1) reads it. Default:
   ``"14 days ago"``.

**jobs.active**
   State groups that --state takes besides the Slurm state names. Default:
   ``"PENDING,RUNNING,CONFIGURING,COMPLETING,SUSPENDED,REQUEUED,RESIZING"``.

**jobs.failed**
   Default: ``"FAILED,TIMEOUT,OUT_OF_MEMORY,NODE_FAIL,BOOT_FAIL,DEADLINE"``.

**jobs.ended**
   Default: ``"COMPLETED,CANCELLED,FAILED,TIMEOUT,OUT_OF_MEMORY,NODE_FAIL,BOOT_FAIL,DEADLINE,PREEMPTED,REVOKED"``.

**jobs.resubmit**
   The tasks resubmit sends again when given a job id: a state group or state names. Default: ``"failed"``.

**logs.dir**
   Folder of the day folders submit sends logs to and of the images of pack logs; relative paths start in the state
   folder. Default: ``"logs"``.

**logs.keep_months**
   Months of images to keep; packing deletes older images whole. Default: ``12``.

**logs.keep_logs**
   Logs to keep across all images; packing deletes the oldest images whole above it. Default: ``200000``.

**logs.gpu_seconds**
   Seconds between the GPU samples that a job submitted with a command after a double hyphen appends to <job>.gpu.tsv
   beside its logs, each task of an array to <job>_<task>.gpu.tsv. Default: ``""``.

**pack.period**
   The span of an image of pack logs, week or month; --period overrides it. Default: ``"month"``.

**pack.name**
   The packer job: its name, partition (empty: the cluster's default), time limit, memory and mksquashfs options.
   Default: ``"slurmctl-pack"``.

**pack.partition**
   Default: ``""``.

**pack.time**
   Default: ``"01:00:00"``.

**pack.mem**
   Default: ``"2G"``.

**pack.options**
   Default: ``"-no-progress"``.

**usage.cpu_low**
   Flags of list usage: a share of the allocation below which use is low, a ratio of peak to average above which use
   is spiky, and the seconds a job must have run before it gets a flag. Default: ``0.5``.

**usage.mem_low**
   Default: ``0.25``.

**usage.gpu_low**
   Default: ``0.3``.

**usage.spike**
   Default: ``4``.

**usage.min_elapsed**
   Default: ``600``.

**nodes.free_states**
   States in which a node takes new jobs; the free CPUs, GPUs and memory of a node in any other state are 0. Default:
   ``"idle,mixed,completing,planned"``.

**nodes.states**
   The node states that --state of list nodes takes, each also by the start of its name. Default:
   ``"allocated,blocked,completing,down,drained,draining,fail,failing,future,idle,inval,maint,mixed,perfctrs,planned,power_down,powered_down,powering_down,powering_up,reboot_issued,reboot_requested,reserved,unknown"``.

**allocation.tres**
   The TRES that list allocation reports, and the filesystems whose lfs quota it reports (empty: none). Default:
   ``"cpu,gres/gpu,mem"``.

**allocation.quota**
   Default: ``""``.

**update.keys**
   The keys update changes. Any other key is an error, but in records on stdin a key that list settings shows passes.
   Default:
   ``"Account,ArrayTaskThrottle,Comment,Deadline,Dependency,ExcNodeList,Features,Gres,JobName,MailType,MailUser,MinMemoryCPU,MinMemoryNode,Nice,NumCPUs,NumNodes,NumTasks,Partition,Priority,QOS,ReqNodeList,Requeue,ReservationName,StartTime,TimeLimit,TimeMin,WorkDir"``.

**submit.values.partition**
   The list command whose first column completes the value of each option of submit. Default: ``"partitions"``.

**submit.values.qos**
   Default: ``"qos"``.

**submit.values.account**
   Default: ``"accounts"``.

**submit.values.nodelist**
   Default: ``"nodes"``.

**submit.values.exclude**
   Default: ``"nodes"``.

**update.values.Partition**
   The list command whose first column completes the value of each key of update. Default: ``"partitions"``.

**update.values.QOS**
   Default: ``"qos"``.

**update.values.Account**
   Default: ``"accounts"``.

**update.values.ExcNodeList**
   Default: ``"nodes"``.

**update.values.ReqNodeList**
   Default: ``"nodes"``.

.. @end settings

EXIT STATUS
===========

**0**
   Success, also when there was nothing to do.

**1**
   A Slurm command failed, an id, name or file matched nothing, or a write did not take effect for every input.

**2**
   A usage error: an unknown command, kind, option, setting or key, a value that does not exist, or a missing value.

ENVIRONMENT
===========

**SLURMCTL_CONFIG_DIR, SLURMCTL_DATA_DIR, SLURMCTL_STATE_DIR, SLURMCTL_CACHE_DIR**
   The folders of the settings for every machine, of this machine's settings, of the logs, and of what completion
   reads; else *$XDG_CONFIG_HOME/slurmctl*, *$XDG_DATA_HOME/slurmctl*, *$XDG_STATE_HOME/slurmctl* and
   *$XDG_CACHE_HOME/slurmctl*, else the XDG defaults. The cache folder is *$SDMR_CACHE_HOME/slurmctl* before the
   XDG one when SDMR_CACHE_HOME is an absolute path, and **list config** shows it with the origin *sdmr*.

**SDMR_CACHE_HOME**
   The base of the cache folder of every SDM&R tool, *slurmctl* below it; a relative path is ignored. It stands after
   SLURMCTL_CACHE_DIR and before XDG_CACHE_HOME.

**NO_COLOR**
   When set, a terminal gets no colors.

FILES
=====

*logs.dir/<YYYY-MM-DD>/*
   The plain logs of the jobs submitted that day.

*logs.dir/<YYYY-MM>.sqfs, logs.dir/<YYYY>-W<WW>.sqfs*
   The packed files of the day folders of one month or ISO week, each at *<YYYY-MM-DD>/<name>*.

*logs.dir/.lock, logs.dir/.days.lock*
   The locks of the packer and of the day folders.

*$SLURMCTL_CACHE_DIR/<KIND>.tsv*
   The records the last **list** *KIND* printed, and options.tsv, the options of sbatch.

EXAMPLES
========

``slurmctl submit --array=0-9 -p gpu run.slurm data/a.csv``
   Submit an array job with an argument for the script.

``slurmctl submit --gres=gpu:1 --time=2:00:00 -- python run.py --rate 0.1``
   Submit a command as the whole job.

``printf '%s\n' 'run --seed 1' 'run --seed 2' | slurmctl submit -p gpu --time=1:00:00``
   Submit two command lines as one array of two tasks.

``slurmctl list allocation | awk -F'\t' '$2 == "submit"'``
   The free job slots of each account, partition and QOS.

``slurmctl list jobs --state failed | slurmctl resubmit -n``
   Show what resubmitting the failed jobs of the project would submit.

``slurmctl list tasks --state pending 1234 | slurmctl cancel``
   Cancel the pending tasks of array job 1234.

``slurmctl update 1234 ArrayTaskThrottle=4 TimeLimit=12:00:00``
   Let four tasks run at once and shorten the time limit.

``slurmctl list usage --gpu 1234``
   CPU, memory, disk and GPU use of a running job, with its flags.

``slurmctl list nodes --partition gpu --state idle,mixed``
   The nodes of a partition that take jobs, with their free resources.

``slurmctl submit --comment=row=r12 -- python run.py``
   Submit a job with a row id beside its commit in its comment.

``slurmctl list jobs --all | awk -F'\t' '$13 ~ /(^|,)row=r12(,|$)/'``
   The jobs of that row, also those submitted with **sbatch --comment=row=r12** itself.

``slurmctl list logs --plain | slurmctl pack logs --period week``
   Fold the plain logs of ended jobs into the week images, as a job.

``slurmctl cat 1234_7.err``
   Print the error log of task 7.

SEE ALSO
========

**sbatch**\ (1), **scancel**\ (1), **scontrol**\ (1), **squeue**\ (1), **sacct**\ (1), **sstat**\ (1), **sinfo**\ (1),
**sshare**\ (1), **mksquashfs**\ (1), **unsquashfs**\ (1)
