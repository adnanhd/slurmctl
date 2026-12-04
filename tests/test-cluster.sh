#!/usr/bin/env bash
# list nodes, partitions, qos, accounts and allocation against stub Slurm commands.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
os='OS=Linux 5.14.0-427 #1 SMP PREEMPT_DYNAMIC Wed May 1 19:11:28 UTC 2024 '
printf '%s\n' \
  "NodeName=kolyoz1 CPUAlloc=16 CPUTot=64 Gres=gpu:4 ${os} RealMemory=1031257 AllocMem=224000 State=MIXED Partitions=gpu,debug CfgTRES=cpu=64,mem=1031257M,billing=64,gres/gpu=4 AllocTRES=cpu=16,mem=224000M,gres/gpu=1" \
  "NodeName=kolyoz10 CPUAlloc=0 CPUTot=64 Gres=gpu:4 RealMemory=1031257 AllocMem=0 State=IDLE+DRAIN Partitions=gpu CfgTRES=cpu=64,mem=1031257M,billing=64,gres/gpu=4 AllocTRES=" \
  "NodeName=cpu3 CPUAlloc=0 CPUTot=128 RealMemory=500000 AllocMem=0 State=IDLE Partitions=cpu CfgTRES=cpu=128,mem=500000M,billing=128 AllocTRES=" \
  >"$STUBS/scontrol.out"
printf '%s\n' 'kolyoz1|gpu*|mixed|none' 'kolyoz1|debug|mixed|none' 'kolyoz10|gpu*|drained*|disk failed|replaced' 'cpu3|cpu|idle|none' >"$STUBS/sinfo.nodes"
printf '%s\n' 'gpu|up|3-00:00:00|37/16/6/59|1792/1552/432/3776' >"$STUBS/sinfo.parts"
cat >"$SANDBOX/bin/sinfo" <<'EOF'
#!/usr/bin/env bash
{ printf 'sinfo'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in *" -s "*) cat "$STUBS/sinfo.parts" ;; *) cat "$STUBS/sinfo.nodes" ;; esac
EOF
chmod +x "$SANDBOX/bin/sinfo"

nodes=$("$S" list nodes)
same "list nodes prints a node once, with its partitions, state and free resources" \
  "kolyoz1	gpu,debug	mixed	48	64	3	4	807257	1031257	-" "$(grep '^kolyoz1	' <<<"$nodes")"
same "a node that takes no jobs has nothing free, and its reason" \
  "kolyoz10	gpu	drained*	0	64	0	4	0	1031257	disk failed|replaced" "$(grep '^kolyoz10	' <<<"$nodes")"
same "nodes sort by name and number" "cpu3 kolyoz1 kolyoz10" "$(cut -f1 <<<"$nodes" | tr '\n' ' ' | sed 's/ $//')"
same "--state takes the start of a state name" "kolyoz10" "$("$S" list nodes --state drain | cut -f1)"
same "--state takes several names" "cpu3 kolyoz1" "$("$S" list nodes --state idle,mix | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
same "list nodes NODE keeps that node" "cpu3	cpu	idle	128	128	0	0	500000	500000	-" "$("$S" list nodes cpu3)"
"$S" list nodes --partition gpu >/dev/null
check "--partition goes to sinfo" has "$(grep '^sinfo' "$STUB_LOG" | tail -1)" "-p gpu"
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[nodes]\nfree_states = "idle"\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
same "nodes.free_states sets the states whose resources count as free" "0" "$("$S" list nodes kolyoz1 | cut -f4)"
rm "$XDG_CONFIG_HOME/slurmctl/config.toml"
same "list partitions prints sinfo's summary per partition" "gpu	up	3-00:00:00	37/16/6/59	1792/1552/432/3776" "$("$S" list partitions)"

cat >"$SANDBOX/bin/sacctmgr" <<'EOF'
#!/usr/bin/env bash
{ printf 'sacctmgr'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in
  *" show assoc "*format=qos*) echo 'romer,romer-short' ;;
  *" show assoc "*) echo 'romer|cuda' ;;
  *" show qos "*) printf '%s\n' 'romer|2000|||cpu=1024|||' 'romer-short|50|06:00:00||cpu=1024|||' ;;
esac
EOF
chmod +x "$SANDBOX/bin/sacctmgr"
same "list qos prints the user's QOS and their limits" \
  "romer	2000	-	-	cpu=1024	-	-	-
romer-short	50	06:00:00	-	cpu=1024	-	-	-" "$("$S" list qos)"
check "list qos asks only for the user's QOS" has "$(grep 'show qos' "$STUB_LOG")" 'show qos romer\,romer-short '
same "list accounts prints the user's accounts" "romer	cuda" "$("$S" list accounts)"
finish
