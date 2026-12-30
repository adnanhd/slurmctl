# settings.awk: ID TAB KEY TAB VALUE for each setting of the jobs of list settings. The input is a line with the id of each job, and
# after it what scontrol show job -o prints for it, of which the first record counts, for an array the first of its tasks; a newline
# of a value stands as a blank. An id of ids, those that the user gave, without a record is an error.

BEGIN { OFS = "\t" }

/^[0-9]+(_([0-9]+|\[[0-9,%-]+\]))?$/ { put(); id = $0; all = ""; done = 0; next }
/^JobId=/ && all != "" { done = 1 }
!done { all = all " " $0 }
END { put(); exit absent("list settings", ids) }

function put(    n, i, m, t, k, v) {
    n = split(all, t, " ")
    for (i = 1; i <= n; i++)
        if (match(t[i], /^[A-Za-z][A-Za-z0-9_\/:]*=/)) { k[++m] = substr(t[i], 1, RLENGTH - 1); v[m] = substr(t[i], RLENGTH + 1) }
        else if (m) v[m] = v[m] " " t[i]
    if (m) has(id)
    for (i = 1; i <= m; i++) { gsub(/\\/, "\\\\", v[i]); print id, k[i], v[i] }
}
