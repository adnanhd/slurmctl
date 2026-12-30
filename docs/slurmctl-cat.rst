DESCRIPTION
===========

Prints the output files of jobs. An id is a job, a task or one stream, as ``1234``, ``1234_7`` or
``1234_7.err``. The stream ``err`` is ``out`` when the job named no error file.

.. shared: input

It also prints another file of a day folder that is named for the id, such as ``1234.gpu.tsv``.

With more than one file, ``==> PATH <==`` stands on standard error before each, or with ``-v`` the line that prints it. A
pending job has no logs. ``-f`` keeps
printing as ``tail -F`` does.

OUTPUT
======

The text of the files, unchanged.

EXAMPLES
========

Print the errors of one task::

    slurmctl cat 1234_7.err

Follow the output of a running job::

    slurmctl cat -f 1234.out

SEE ALSO
========

**slurmctl**\(1), **slurmctl-list**\(1), **slurmctl-watch**\(1)
