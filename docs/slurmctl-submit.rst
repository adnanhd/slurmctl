DESCRIPTION
===========

Sends a job with sbatch and prints its id. Every sbatch option is passed on, before or after SCRIPT. The words after
SCRIPT go to the script, and ``--`` after it ends the options.

``submit -- CMD [ARG...]`` sends one command as the whole job. Each word reaches the command as it was typed, and the
job is named after the command, a blank in the name as ``_``.

Without a script or ``--``, each line on standard input is a command.

One line makes one job. N lines make one array with tasks 0 to N-1, where task I runs line I+1. ``--array`` cannot be given
then.

The job is named after the first command of the lines. ``update ID ArrayTaskThrottle=N`` limits how many tasks of an
array run at once. With no script, ``--`` or lines, nothing is sent.

A script that is not found in the current folder is looked for in the project folder.

The comment of the job holds the items commit, branch, remote and project of the current folder, as far as git knows
them. The items of ``--comment``, else of the script's ``#SBATCH`` line, follow; an item of yours replaces one of the
same key.

Items are ``KEY=VALUE`` or plain text, apart by commas. A blank, a control byte, a comma and a ``%`` that does not start
a code are written as ``%XX``.

Slurm keeps the comment in its accounting only where ``AccountingStoreFlags`` has ``job_comment``. Elsewhere it is read
from the submit line that accounting keeps.

Each task writes to ``JOB.out`` and ``JOB.err``, or ``JOB_TASK.out`` and ``JOB_TASK.err``, in the folder of the day
below ``logs.dir``. An output or error file named by an option or by the script is used instead.

A job with a GPU that is sent with ``--`` or as lines also writes a GPU sample every ``logs.gpu_seconds`` to
``JOB.gpu.tsv``, or ``JOB_TASK.gpu.tsv``.

``--dry-run`` after ``submit`` prints the sbatch command and sends nothing, as ``-n`` before ``submit`` does. A ``-n``
or a ``-v`` after ``submit`` belongs to sbatch.

A value of an option named in ``submit.values``, such as a partition, must be one that Slurm lists.

EXIT STATUS
===========

.. shared: exit-status

other
   The exit status of sbatch when it refuses the job

EXAMPLES
========

Send one command without a script::

    slurmctl submit --gres=gpu:1 --time=2:00:00 -- python run.py --rate 0.1

Send two commands as one array::

    printf '%s\n' 'run --seed 1' 'run --seed 2' | slurmctl submit -p gpu

Note the row r12 in the comment::

    slurmctl submit --comment=row=r12 -- python run.py

SEE ALSO
========

**slurmctl**\(1), **slurmctl-resubmit**\(1), **slurmctl**\(5), **sbatch**\(1)
