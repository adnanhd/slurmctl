DESCRIPTION
===========

``pack logs`` folds the day folder files of the named jobs, logs and GPU samples, into one image per month or ISO week.
It then deletes the packed files.

.. shared: input

Run outside a Slurm job, it sends a job named ``pack.name`` that runs the same ``pack logs``. Only one such job runs at
a time, and nothing is packed on the login node.

That job locks the log folder, adds the files to a copy of each image and puts the copy in its place. A reader sees the
old image or the new one.

Then it deletes the oldest whole images beyond ``logs.keep_months`` or ``logs.keep_logs``. These logs are gone. The
newest image stays.

A queued job keeps its files. An emptied day folder is removed, unless it is today's or a queued job uses that day.

Logs outside the day folders stay where they are. A job with only such logs is left out without an error.

In an image a file is ``DAY/NAME``, or ``DAY_N/NAME`` for a day folder packed again. The job needs mksquashfs and
unsquashfs.

OUTPUT
======

Inside the packing job, one record of file and image for each file packed. Outside it, the id of the job sent.

EXAMPLES
========

Pack the logs of two jobs by week::

    slurmctl pack logs --period week 1234 1240

SEE ALSO
========

**slurmctl**\(1), **slurmctl-cat**\(1), **slurmctl**\(5), **mksquashfs**\(1), **unsquashfs**\(1)
