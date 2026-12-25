DESCRIPTION
===========

Sends a job again from its working folder, with the words of the submit line that Slurm accounting keeps. A job that
accounting does not hold cannot be sent again.

The old ``--parsable``, ``--array``, ``--chdir`` and day folder logs are left out. The comment is written anew, with the
items you gave yourself. The script and its arguments, or the command, stay.

Of an array only the tasks in a state of ``jobs.resubmit`` are sent, and a job with none is named. ``JOB_TASK`` sends
that one task.

.. shared: input

Accounting keeps the submit line as words joined by spaces. The text of ``--wrap``, of ``-- CMD`` and of command lines
comes back whole.

A value before it that had several blanks in a row comes back with single ones. An option value with a blank before a
script does not come back.

A note says when the folder is now at another commit than the job was. The job runs the files as they are now.

OUTPUT
======

The id of each new job, one per line. With ``-n`` the sbatch commands are printed and nothing is sent.

EXAMPLES
========

Send the failed tasks of one job again::

    slurmctl resubmit 1234

See the commands for all failed jobs::

    slurmctl list jobs --state failed | slurmctl resubmit -n

SEE ALSO
========

**slurmctl**\(1), **slurmctl-submit**\(1), **slurmctl**\(5), **sacct**\(1)
