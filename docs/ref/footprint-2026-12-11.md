# Awake footprint on macOS arm64, 2026-12-11

## Scope

Two isolated homes on one M5 Pro, one single-node VM per build. The
baseline used the local binaries built for f13cee6. Its runtime and
packaging sources are unchanged in 75863d7. The candidate adds the
earlier mirror sweep, stripped assets, read-ahead cap and snapshotter
read path. Both used Kubernetes v1.36.6, SQLite, two vCPUs, 2048 MiB
and `VK8S_IDLE_SLEEP=0`. No gVisor or etcd set was attached.

These are exploratory paired measurements. The two VMs ran concurrently
with regression tests and other activity. The timings and CPU figures
need repeated quiet runs for comparisons between products. The older
[market comparison](bench-round1.md) used different builds and a
different protocol.

## Measurements

Both runs started with empty image and layer stores. After the node
became Ready and CoreDNS rolled out, the three system pods were Running.
Each sample sums CPU time deltas across the VMM, image cache and layer
server, divided by elapsed time as a percentage of one core. Memory
sums the same processes' `phys_footprint` at the end of the window using
macOS `footprint`. Disk counts allocated blocks under the isolated
`.vk8s` plus the host binary, kernel, initramfs, base, node, control
plane and sparse data template once per installation. The local assets
were outside those homes. Those fixed files accounted for 208.24 MiB
before and 193.16 MiB after. APFS allocated blocks can exceed the
logical image lengths reported in STATUS.

| Sample after rollout | CPU before | CPU after | MiB memory before | After | MiB disk before | After |
|---|---:|---:|---:|---:|---:|---:|
| Minutes 2–4 | 4.208% | 4.025% | 1289 | 1137 | 433.3 | 416.6 |
| Minutes 10–12 | 4.175% | 4.325% | 1319 | 1184 | 433.4 | 332.6 |
| First minute with nginx | 4.150% | 3.966% | 1414 | 1267 | 594.6 | 493.8 |

The nginx image used the digest in `scripts/bench/lightest.sh`. Both
pods reached Ready and returned the welcome page to a request from the
flannel pod. The last row includes the new image's cached blobs before
expiry. The second row includes cleanup of the candidate's boot images.
The baseline's hourly sweep would also free those duplicates eventually.

## Where the savings came from

- Five minutes after boot, the four read-only virtio disks had
  `read_ahead_kb` of 256 instead of 8192. The data disk stayed at 8192.
  Active plus inactive file pages fell from 672,864 to 517,532 KiB.
  Anonymous pages alone still took 412,700 KiB on the candidate.
- After 12 minutes the snapshotter log held 50,937 bytes instead of
  466,175. The baseline logged 3,478 Stat or Usage calls. The candidate
  omitted those successful calls while keeping errors and operations
  that change state.
- At that point the shared layers took 118,628 KiB on each build.
  The mirror cache took 87,376 KiB on the baseline and 116 KiB on the
  candidate. The earlier sweep respects the existing ten-minute grace
  and a cache hit still renews a blob's lifetime.

The 80% targets for the second row are 264 MiB memory, 0.835% of a
core and 86.7 MiB disk. The fixed installation alone exceeds the disk
target, and the guest's anonymous pages exceed the memory target.

## Ten-minute check

A second fresh pair ran from minute 2 to minute 12 after rollout.
This run used the final host binary, including the idle proxy change.
Sleep was disabled as before. Each host binary, the VM and both
background services had separate paths so process accounting did not
include the regression VMs. The CPU difference is small and the shorter
windows above went in both directions.

| Metric | 75863d7 runtime | Candidate | Reduction |
|---|---:|---:|---:|
| Host physical footprint | 1309 MiB | 1174 MiB | 10.3% |
| CPU, one core | 4.766% | 4.680% | 1.8% |
| Total allocated disk | 432.5 MiB | 332.8 MiB | 23.0% |
| Snapshotter log | 466,310 bytes | 50,965 bytes | 89.1% |

A separate VM with `--idle-sleep 45s` hibernated twice. Each time an
API request woke it, `/readyz` returned `ok`, the node was Ready and
the system pod UIDs and restart counts matched their initial values.

## Hibernation

A fresh pair used `--idle-sleep 45s` after the regression VMs stopped.
Both hibernated after rollout. Over the next four minutes the VMM,
idle proxy, mirror and layer server together used 0.20 CPU seconds
before and 0.13 after (0.083% and 0.054% of a core). These are small
deltas with per-process times measured to 0.01 seconds. Sleeping
physical footprint increased from 55 to 62 MiB in this pair. Both
woke on an API request and returned `ok` with a Ready node.

The VMM unlinks its open hibernation file, so `du` misses it. On macOS
we queried the VMM's open vnode descriptors with `proc_pidfdinfo`
and `PROC_PIDFDVNODEINFO`. The unlinked RAM files had 2,787,008 and
2,480,832 allocated 512-byte blocks (1360.8 and 1211.3 MiB). Adding
those to the visible state (229,284 and 229,176 KiB) and fixed files
gives about 1793 and 1628 MiB total disk while asleep. Neither mirror
had reached its first cleanup deadline.

## Tuned K3s comparison

On the same machine, `CPUS=2 MEM_MIB=2048 scripts/bench/lightest.sh
lima-k3s-tuned 2 10` in a fresh isolated home ran Lima 2.3.1 with K3s
v1.37.2+k3s1. Its ten-minute window overlapped most of the second pair.
It measured 2082 MiB physical footprint, 4.19% of one core and 1547 MiB
allocated for Lima state and its image cache. That disk figure excludes
the host's Lima installation and cached K3s installer. In this sample
vk8s used less memory and disk and more CPU. The runs used different
Kubernetes versions and overlapping workloads. They establish no
market-wide ranking.
