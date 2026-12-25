DESCRIPTION
===========

Cancels queued or running jobs with scancel. An id is a job, or ``JOB_TASK`` for one task of an array.

.. shared: input

An id that is not in your queue is named and fails; the others are still cancelled. If squeue cannot be read, every id
is handed to scancel.

OUTPUT
======

One line for each id handed to scancel. With ``-n`` these ids are printed and nothing is cancelled.

EXAMPLES
========

Cancel a job and one task of another::

    slurmctl cancel 1234 1250_7

Cancel the waiting tasks of a job::

    slurmctl list tasks --state pending 1234 | slurmctl cancel

SEE ALSO
========

**slurmctl**\(1), **slurmctl-list**\(1), **scancel**\(1)
