#!/usr/bin/env bash
# list nodes, partitions, qos, accounts and allocation against stub Slurm commands.
set -u
. "$(dirname "$0")/lib.sh"
sandbox
os='OS=Linux 5.14.0-427 #1 SMP PREEMPT_DYNAMIC Wed May 1 19:11:28 UTC 2024 '
printf '%s\n' \
  "NodeName=kolyoz1 CPUAlloc=16 CPUTot=64 AvailableFeatures=H100,nvme ActiveFeatures=H100,nvme Gres=gpu:4 GresUsed=gpu:1 ${os} RealMemory=1031257 AllocMem=224000 State=MIXED Partitions=gpu,debug CfgTRES=cpu=64,mem=1031257M,billing=64,gres/gpu=4 AllocTRES=cpu=16,mem=224000M,gres/gpu=1" \
  "NodeName=kolyoz10 CPUAlloc=0 CPUTot=64 AvailableFeatures=(null) Gres=gpu:rtx3090:3(S:0-1),shard:8,gpu:titanx:1 GresUsed=gpu:rtx3090:2(IDX:0,2),shard:0,gpu:titanx:0(IDX:N/A) RealMemory=1031257 AllocMem=0 State=IDLE+DRAIN Partitions=gpu CfgTRES=cpu=64,mem=1031257M,billing=64,gres/gpu=4 AllocTRES=" \
  "NodeName=cpu3 CPUAlloc=0 CPUTot=128 RealMemory=500000 AllocMem=0 State=IDLE Partitions=cpu CfgTRES=cpu=128,mem=500000M,billing=128 AllocTRES=" \
  >"$STUBS/scontrol.out"
printf '%s\n' 'kolyoz1|gpu*|mixed|none' 'kolyoz1|debug|mixed|none' 'kolyoz10|gpu*|drained*|disk failed|replaced' 'cpu3|cpu|idle|none' >"$STUBS/sinfo.nodes"
printf '%s\n' 'gpu|up|3-00:00:00|37/16/6/59|1792/1552/432/3776' >"$STUBS/sinfo.parts"
cat >"$SANDBOX/bin/sinfo" <<'EOF'
#!/usr/bin/env bash
{ printf 'sinfo'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in
  *" -a "*" -p "* | *" -p "*" -a "*) echo "sinfo: error: Conflicting options, -a and -p, specified. Please choose one or the other." >&2; exit 1 ;;
  *" -s "*) cat "$STUBS/sinfo.parts" ;;
  *) cat "$STUBS/sinfo.nodes" ;;
esac
EOF
chmod +x "$SANDBOX/bin/sinfo"

nodes=$("$S" list nodes)
same "list nodes prints a node once, with its partitions, state and free resources" \
  "kolyoz1	gpu,debug	mixed	48	64	3	4	807257	1031257	-	gpu:1/4	H100,nvme" "$(grep '^kolyoz1	' <<<"$nodes")"
same "a node that takes no jobs has nothing free, and its reason" \
  "kolyoz10	gpu	drained*	0	64	0	4	0	1031257	disk failed|replaced" "$(grep '^kolyoz10	' <<<"$nodes" | cut -f1-10)"
same "its GPUs stand by type, those in use before all of them" "rtx3090:2/3,titanx:0/1	-" "$(grep '^kolyoz10	' <<<"$nodes" | cut -f11-)"
same "nodes sort by name and number" "cpu3 kolyoz1 kolyoz10" "$(cut -f1 <<<"$nodes" | tr '\n' ' ' | sed 's/ $//')"
same "--state takes the start of a state name" "kolyoz10" "$("$S" list nodes --state drain | cut -f1)"
same "--state takes several names" "cpu3 kolyoz1" "$("$S" list nodes --state idle,mix | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
same "list nodes NODE keeps that node" "cpu3	cpu	idle	128	128	0	0	500000	500000	-	-	-" "$("$S" list nodes cpu3)"
"$S" list nodes --partition gpu >/dev/null && rc=0 || rc=$?
check "--partition goes to sinfo, which refuses -a beside it" test "$rc $(grep '^sinfo' "$STUB_LOG" | tail -1 | cut -c1-12)" = "0 sinfo -p gpu"
mkdir -p "$XDG_CONFIG_HOME/slurmctl"
printf '[nodes]\nfree_states = "idle"\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
same "nodes.free_states sets the states whose resources count as free" "0" "$("$S" list nodes kolyoz1 | cut -f4)"
rm "$XDG_CONFIG_HOME/slurmctl/config.toml"
same "list partitions prints sinfo's summary per partition" "gpu	up	3-00:00:00	37/16/6/59	1792/1552/432/3776" "$("$S" list partitions)"
same "list partitions and list nodes show hidden partitions too (sinfo -a)" "0" "$(grep '^sinfo' "$STUB_LOG" | grep -v -- " -p " | grep -vc -- " -a ")"
same "and the nodes of hidden partitions (scontrol -a)" "0" "$(grep '^scontrol' "$STUB_LOG" | grep -vc -- "^scontrol -a ")"

cat >"$SANDBOX/bin/sacctmgr" <<'EOF'
#!/usr/bin/env bash
{ printf 'sacctmgr'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in
  *" format=qos "*) echo 'romer,romer-short' ;;
  *" format=account "*) echo 'romer' ;;
  *" format=account,partition,qos "*) echo 'romer||romer,romer-short' ;;
  *" format=account,cluster "*) echo 'romer|cuda' ;;
  *" show qos "*) printf '%s\n' 'romer|2000|||cpu=1024|||' 'romer-short|50|06:00:00||cpu=1024|||' ;;
esac
EOF
chmod +x "$SANDBOX/bin/sacctmgr"
same "list qos prints the user's QOS and their limits" \
  "romer	2000	-	-	cpu=1024	-	-	-
romer-short	50	06:00:00	-	cpu=1024	-	-	-" "$("$S" list qos)"
check "list qos asks only for the user's QOS" has "$(grep 'show qos' "$STUB_LOG")" 'show qos romer\,romer-short '
same "list accounts prints the user's accounts" "romer	cuda" "$("$S" list accounts)"

# the limits of the account, the user's association and the QOS, and the group quota
cat >"$STUBS/assoc.out" <<'EOF'
Current Association Manager state

Association Records

ClusterName=cuda Account=romer UserName= Partition= Priority=0 ID=42
    SharesRaw/Norm/Level/Factor=1/0.00/356/0.00
    ParentAccount=root(1) Lft=2744 DefAssoc=No
    GrpJobs=N(34) GrpJobsAccrue=N(6)
    GrpSubmitJobs=400(85) GrpWall=N(27695689.53)
    GrpTRES=cpu=2048(992),mem=N(11172608),energy=N(0),node=N(27),gres/gpu=N(62)
    GrpTRESMins=cpu=N(575953916),mem=N(5365626810437),gres/gpu=N(37109975)
    MaxJobs= MaxJobsAccrue= MaxSubmitJobs= MaxWallPJ=
    MaxTRESPJ=
    Comment=(null)
ClusterName=cuda Account=romer UserName=alice(11435) Partition= Priority=0 ID=174
    GrpTRES=cpu=256(512),mem=N(5171200),gres/gpu=N(32)
ClusterName=cuda Account=romer UserName=bob(15726) Partition= Priority=0 ID=175
    GrpTRES=cpu=N(5)
EOF
cat >"$STUBS/qos.out" <<'EOF'
Current Association Manager state

QOS Records

QOS=romer(14)
    UsageRaw=8030438047.000000
    GrpJobs=N(10) GrpJobsAccrue=N(1) GrpSubmitJobs=N(17) GrpWall=N(6320700.90)
    MaxWallPJ=
    Priority=2000
    Account Limits
      romer
        MaxJobsPA=N(10) MaxJobsAccruePA=N(1) MaxSubmitJobsPA=N(17)
        MaxTRESPA=cpu=1024(304),mem=N(3537408),gres/gpu=N(19)
      zbudak
        MaxTRESPA=cpu=1024(0),mem=N(0)
    User Limits
      bob(15726)
        MaxTRESPU=cpu=N(0)
      alice(11435)
        MaxJobsPU=N(3) MaxSubmitJobsPU=100(97)
        MaxTRESPU=cpu=N(192),gres/gpu=N(12)
EOF
cat >"$SANDBOX/bin/scontrol" <<'EOF'
#!/usr/bin/env bash
{ printf 'scontrol'; printf ' %q' "$@"; echo; } >>"$STUB_LOG"
case " $* " in
  *" flags=assoc "*) cat "$STUBS/assoc.out" ;;
  *" flags=qos "*) cat "$STUBS/qos.out" ;;
  *" -a show partition "*) cat "$STUBS/partitions.out" ;;
  *" show partition "*) grep -v Hidden=YES "$STUBS/partitions.out" ;;
  *" show config "*) printf '%s\n' 'ClusterName             = cuda' 'MaxArraySize            = 100' ;;
  *) cat "$STUBS/scontrol.out" ;;
esac
EOF
chmod +x "$SANDBOX/bin/scontrol"
printf '%s\n' 'Disk quotas for grp alice (gid 11435):' '/arf/a/very/long/mount/point' \
  '                1827411456*  2097152000 2147483648       -  772132  1000000 1200000       -' >"$STUBS/lfs.out"
printf '%s\n' 'PartitionName=gpu AllowGroups=ALL AllowAccounts=ALL AllowQos=ALL Default=YES QoS=N/A State=UP' \
  'PartitionName=cpu AllowGroups=ALL AllowAccounts=ALL AllowQos=ALL DenyQos=romer-short QoS=part-cpu Hidden=YES State=UP' \
  'PartitionName=lab AllowGroups=nobody-here AllowAccounts=ALL AllowQos=ALL QoS=N/A State=UP' \
  'PartitionName=other AllowGroups=ALL AllowAccounts=zbudak AllowQos=ALL QoS=N/A State=UP' >"$STUBS/partitions.out"
alloc=$("$S" list allocation)
same "list allocation prints each limit of the account with its use and what is free" \
  "romer	GrpJobs	jobs	34	-	-
romer	GrpJobsAccrue	jobs	6	-	-
romer	GrpSubmitJobs	jobs	85	400	315
romer	GrpWall	wall	27695689.53	-	-
romer	GrpTRES	cpu	992	2048	1056
romer	GrpTRES	mem	11172608	-	-
romer	GrpTRES	gres/gpu	62	-	-
romer	GrpTRESMins	cpu	575953916	-	-
romer	GrpTRESMins	mem	5365626810437	-	-
romer	GrpTRESMins	gres/gpu	37109975	-	-" "$(grep '^romer	' <<<"$alloc")"
same "the user's association is ACCOUNT/USER, over its limit when lowered" "romer/alice	GrpTRES	cpu	512	256	-256" "$(grep '^romer/alice	GrpTRES	cpu' <<<"$alloc")"
same "a QOS keeps its own limits, the account's and the user's" \
  "qos:romer/romer	MaxTRESPA	cpu	304	1024	720
qos:romer/alice	MaxTRESPU	cpu	192	-	-" "$(grep -E '^qos:romer/(romer|alice)	MaxTRES..	cpu' <<<"$alloc")"
check "a QOS leaves out other accounts and users" test "$(grep -c 'zbudak\|bob' <<<"$alloc")" = 0
same "each account, partition and QOS the user may submit to has its free job slots under the tightest limit" \
  "romer/cpu/romer	submit	jobs	97	100	3
romer/gpu/romer	submit	jobs	97	100	3
romer/gpu/romer-short	submit	jobs	85	400	315" "$(grep '	submit	' <<<"$alloc" | sort)"
same "the largest array the cluster takes" "cuda	MaxArraySize	tasks	-	100	-" "$(grep MaxArraySize <<<"$alloc")"
check "without allocation.quota no quota is read" not_called lfs
printf '[allocation]\nquota = "/arf/a/very/long/mount/point"\n' >"$XDG_CONFIG_HOME/slurmctl/config.toml"
same "allocation.quota adds the group quota of each filesystem" \
  "/arf/a/very/long/mount/point:$(id -gn)	quota	bytes	1871269330944	2147483648000	276214317056
/arf/a/very/long/mount/point:$(id -gn)	limit	bytes	1871269330944	2199023255552	327753924608
/arf/a/very/long/mount/point:$(id -gn)	quota	files	772132	1000000	227868
/arf/a/very/long/mount/point:$(id -gn)	limit	files	772132	1200000	427868" "$("$S" list allocation | grep '^/arf')"
same "--users adds the association of every user" "romer/bob	GrpTRES	cpu	5	-	-" "$("$S" list allocation --users | grep '^romer/bob')"

# partitions and filesystems whose names read as one number are two
cat >"$SANDBOX/bin/sacctmgr" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" format=account,partition,qos "*) cat "$STUBS/assocs.out" ;;
  *" format=account "*) echo romer ;;
esac
EOF
for twin in 6910e5404744:1234e5678901 100000000000:0001e0000011 012345678901:12345678901 1.0:1 +1:1; do
  one=${twin%%:*} two=${twin#*:}
  printf 'romer|%s|romer\n' "$one" >"$STUBS/assocs.out"
  printf 'PartitionName=%s AllowGroups=ALL AllowAccounts=ALL AllowQos=ALL QoS=N/A State=UP\n' "$one" "$two" >"$STUBS/partitions.out"
  printf '[allocation]\nquota = "%s"\n' "$one" >"$XDG_CONFIG_HOME/slurmctl/config.toml"
  printf '%s\n' 'Disk quotas for grp alice (gid 11435):' "$two 1 2 3 - 4 5 6 -" >"$STUBS/lfs.out"
  alloc=$("$S" list allocation)
  same "an association of partition $one submits there, never to $two" "romer/$one/romer" "$(grep '	submit	' <<<"$alloc" | cut -f1)"
  check "the quota lfs prints for $two is not that of $one" test "$(grep -c -F "$one:$(id -gn)" <<<"$alloc")" = 0
done

# a filesystem whose path holds \t or \\ keeps it in the id of its quota
for fs in '/arf/q\tr' '/arf/q\\r'; do
  printf '[allocation]\nquota = "%s"\n' "$fs" >"$XDG_CONFIG_HOME/slurmctl/config.toml"
  printf '%s\n' 'Disk quotas for grp alice (gid 11435):' "$fs" '   1 2 3 - 4 5 6 -' >"$STUBS/lfs.out"
  same "the quota of $fs has its four rows under its path" 4 "$("$S" list allocation | grep -c -F "$fs:$(id -gn)"$'\t')"
done
finish
