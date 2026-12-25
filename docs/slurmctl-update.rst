DESCRIPTION
===========

Changes settings of queued or running jobs with scontrol. Each ``KEY=VALUE`` is set on each ID.

Without arguments it reads records of id, key and value, as ``list settings`` prints them. With neither it does nothing.

A key is one of ``update.keys``, in capitals or not. Any other key is an error, except in a record whose key
``list settings`` shows; such a record is skipped. So the whole list can be edited and fed back.

A value that means what the job already has is no change, as a time limit in minutes or in the form of scontrol, or
memory with or without its unit. A job without a change is left alone.

Of the settings typed as ``KEY=VALUE`` all go to scontrol when one of them changes, since some clusters ask for the time
limit in each change. Of records only the changes do.

A value of a key named in ``update.values``, such as a partition, must be one that Slurm lists.

If scontrol refuses the change, the job is read again, what did take effect is printed, and the command fails.

OUTPUT
======

One record of id, key and value for each setting changed. With ``-n`` the same records are printed and nothing changes.

EXAMPLES
========

Run four tasks at once, twelve hours::

    slurmctl update 1234 ArrayTaskThrottle=4 TimeLimit=12:00:00

SEE ALSO
========

**slurmctl**\(1), **slurmctl-list**\(1), **slurmctl**\(5), **scontrol**\(1)
