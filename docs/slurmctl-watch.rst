DESCRIPTION
===========

Waits for jobs. It asks squeue and sacct for the tasks of the ids every ``watch.seconds`` seconds and prints a task when
its state has changed since the last look. It ends when all of them have ended.

.. shared: input

At the first look every task is printed. A task that Slurm does not show at a later look, as when squeue fails, keeps its
state and is still waited for.

An id that no job has is named, and the others are waited for.

OUTPUT
======

The record of ``list tasks`` for each task at the first look, and again at each change of its state. With ``-v`` the
line of the first look is printed, and those of the later ones are not.

EXIT STATUS
===========

0
   Every task completed
1
   A task did not complete, or an id matched no job
2
   A wrong command, option, argument or setting

EXAMPLES
========

Wait for a job, then read its output::

    slurmctl watch 1234 && slurmctl cat 1234

Wait for the jobs of this project::

    slurmctl list jobs --state active | slurmctl watch

SEE ALSO
========

**slurmctl**\(1), **slurmctl-list**\(1), **slurmctl-cat**\(1), **slurmctl**\(5), **squeue**\(1), **sacct**\(1)
