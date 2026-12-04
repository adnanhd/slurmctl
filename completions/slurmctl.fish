# fish completion of slurmctl: the candidates come from `slurmctl complete`.
function __slurmctl_complete
    set -l words (commandline -opc)
    set -e words[1]
    set -l out (slurmctl complete -- $words (commandline -ct) 2>/dev/null)
    if test $status -eq 3
        __fish_complete_path (commandline -ct)
    else
        printf '%s\n' $out
    end
end
complete -c slurmctl -f -a '(__slurmctl_complete)'
