# fields.awk: the fields of each line of sacctmgr -P, which | separates, as a record: apart by tabs, - for an empty one.
BEGIN { FS = "|"; OFS = "\t" }
{ for (i = 1; i <= NF; i++) if ($i == "") $i = "-"; $1 = $1; print }
