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

## Follow-up on transparent huge pages

The guest kernel selected `always` for transparent huge pages. In one
probe, 331,776 of 417,104 KiB of anonymous memory used huge pages.
The new host adds `transparent_hugepage=madvise` to the guest command
line when no policy is present. Applications can still ask for huge
pages. The kernel reported `always [madvise] never` on the rebuilt
host. A separate probe also showed that the guest's idle reclaim ran.
It reclaimed 209,083 pages, then the guest refaulted 80,155 pages by
the first sample after reclaim. Much of the file cache returned.

A new pair compared 260dc3e with the rebuilt host using the same
guest assets. Both ran awake with the published VMM dependency. The
ten-minute sample began two minutes after rollout and overlapped local
builds and VMM tests. This pair isolates the command-line change. The
earlier 75863d7 measurements came from a different run.

| Metric | 260dc3e | With madvise |
|---|---:|---:|
| Host physical footprint | 1201 MiB | 1096 MiB |
| Guest anonymous pages | 409,808 KiB | 351,620 KiB |
| Guest anonymous huge pages | 311,296 KiB | 0 KiB |
| CPU, one core | 5.396% | 5.393% |
| Total allocated disk | 333.0 MiB | 333.0 MiB |
| Host physical footprint with nginx | 1294 MiB | 1207 MiB |
| CPU, first minute with nginx | 6.900% | 8.000% |

Both nginx pods served the welcome page. Host physical footprint fell
8.7% in the ten-minute sample and 6.7% with nginx. The short nginx
sample showed higher CPU with madvise. This run establishes no CPU
saving from the huge page change.

## Follow-up on sleeping disk

Two local builds embedded bend-vmm from its source directory, one at
5fe7788 and one at 327d16d. Both included the new huge page default.
The standard vk8s build still pins the released VMM. These numbers
apply to the local builds only.

On a fresh snapshot the VMM checks for zero ranges every 4 KiB within
each 64 KiB chunk and combines adjacent writes up to 1 MiB. Incremental
snapshots retain the existing checks for chunks shared with a base.
The VMM's mixed-page snapshot test allocated 525 MiB before and 436 MiB
after. Checksums matched after restoring each snapshot.

The following measurements count just the open, unlinked hibernation
file using the same descriptor method as above. Each pair used two
isolated homes and a 45-second sleep timeout. The repeat reused the
image stores and created new clusters. Every wake returned a successful
readiness response and preserved pod UIDs and restart counts.

| Hibernation | Before (MiB) | After (MiB) | Reduction |
|---|---:|---:|---:|
| Fresh pair | 1148.0 | 964.6 | 16.0% |
| Repeat, first sleep | 1120.4 | 932.2 | 16.8% |
| Repeat, second sleep | 1198.9 | 1067.5 | 11.0% |

These are separate VMs with different memory contents. The repeat's
timed API requests through wake took 113–161 ms before and 160–187 ms
after, including CLI startup. Two requests per build provide too little
evidence for a latency conclusion.

## Shared store follow-up, 2026-12-12

Another awake pair used the same guest assets with df080ce and a host
writing zstd level 1 instead of LZ4. Both used the published VMM and
the madvise kernel setting. From fresh homes, time to node Ready and
CoreDNS rollout was 36 seconds for LZ4 and 35 for zstd. The ten-minute
sample again began two minutes after rollout. Both homes passed the
mirror cleanup deadline. The new host binary allocated 20 KiB more.
The figures include the fixed files as above.

| Metric | LZ4 | zstd |
|---|---:|---:|
| System layers (28 files plus records) | 118,628 KiB | 90,060 KiB |
| Total allocated disk | 332.8 MiB | 304.9 MiB |
| Physical footprint | 1105 MiB | 1103 MiB |
| CPU, one core | 4.130% | 4.066% |
| Layers with nginx (35 files plus records) | 213,124 KiB | 164,764 KiB |
| Total allocated disk with nginx | 494.2 MiB | 446.8 MiB |
| Physical footprint with nginx | 1214 MiB | 1202 MiB |
| CPU, first minute with nginx | 4.050% | 4.016% |

Both nginx pods served the welcome page (14 and 11 seconds from
submission respectively). The store shrank 24.1% for the boot images
and 22.7% with nginx. The second sample still includes nginx's mirror
blobs. Builds, mixed-store checks and regressions ran concurrently.
The small differences in CPU, memory and elapsed time need further
trials. See the [writer measurements](layers-compress.md) for CPU
during image creation and compatibility tests.

## Disk budget after stripping the CNI plugins

An 80% reduction from 432.5 MiB leaves 86.5 MiB for the entire awake
installation. A shared executable for the six Kubernetes tools alone
cannot close the gap with the other assets held fixed.

For an optimistic estimate, omit kubelet, kubeadm, kubectl,
kube-apiserver, kube-controller-manager and kube-scheduler entirely.
Also omit all four CNI plugins, the shared image store, data disks,
filesystem metadata and allocation padding. On the local arm64 builds
the remaining files already total 88.61 MiB.

| Component | Bytes |
|---|---:|
| Host executable after local symbol removal | 11,879,888 |
| Alpine kernel | 10,424,832 |
| Base image | 11,960,320 |
| Initramfs | 1,359,872 |
| containerd, its runc shim, runc, ctr, pause tar, kube-router, kine and etcdctl | 57,294,515 |

The last row sums the stored data block lengths in the node and control
plane SquashFS regular-file inodes, excluding fragments and stripping
the raw-block flag. The other rows use file lengths. These figures
combine local builds for budgeting. They do not measure a new cluster.
Even a shared Kubernetes build would need additional reductions in the
runtime and boot images to meet the target.

## Sequential runs on December 12

Two fresh isolated homes on the same Mac, one VM at a time, with the
same sizing and sleep disabled as above. Each run settled for two
minutes after rollout, then measured ten minutes of idle CPU and
sampled memory and disk at the end. Both passed /readyz with all three
system pods Running and zero restarts. There were no concurrent builds
or test clusters. The December 11 baseline had concurrent activity.

These runs used the saved stripped host and the guest generated for
the earlier control-plane experiment, with the stripped CNI plugins and
smaller data template. The first guest was rebuilt from the saved C
with the loop configuration from e7b163f. The second used the original
guest. Neither run includes subsequent Bend changes or the unpublished
local bend-vmm changes. Full rebuilds exceeded the compiler memory cap.

| Metric | Direct first | Buffered second |
|---|---:|---:|
| Loop devices reporting direct reads | 28/28 | 0/28 |
| Guest Buffers, KiB | 3,212 | 50,816 |
| Guest Cached, KiB | 595,120 | 503,456 |
| Guest AnonPages, KiB | 344,340 | 344,072 |
| Host physical footprint, MiB | 1,165 | 1,097 |
| CPU, one core | 9.873% | 10.378% |
| Allocated disk, MiB | 297.3 | 286.0 |

The smaller buffer count did not translate into a smaller host
footprint. Keep buffered reads by default. Both CPU results exceed
the earlier 4.766% baseline. This pair cannot explain the difference
or establish a CPU improvement. A quiet baseline and current build
under matched conditions are still needed.

Between runs, creating and removing temporary APFS clones released
10,620 KiB of excess allocation on node.img and 616 KiB on base.img.
That accounts for nearly all the disk difference. With this step in
mksqfs.sh the rebuilt files matched byte for byte and occupied 72,300
and 11,680 KiB respectively. The buffered run counted 181,836 KiB of
fixed files and 110,988 KiB under the isolated home. The effect depends
on filesystem allocation and may be absent on downloaded assets.

### Matched baseline and guest Go scheduling

Two more fresh homes ran sequentially under the December 12 protocol.
The reference used the saved December 9 host and guest assets from the
original baseline. The scheduling experiment used the buffered candidate
above with one change in its private initramfs. Stage 0 exported
`GOMAXPROCS=1` before switching root. Each Go process could still use
multiple OS threads but normally ran Go code on only one CPU at a time.
The VM retained two vCPUs. All system pods stayed Ready with no restarts.

| Single ten-minute window | CPU, one core | Physical footprint | Allocated disk |
|---|---:|---:|---:|
| Original build | 9.555% | 1,332 MiB | 433.9 MiB |
| Buffered candidate | 10.378% | 1,097 MiB | 286.0 MiB |
| Buffered with stage 0 export | 8.335% | 1,120 MiB | 285.9 MiB |

The scheduling trial used 19.7% less CPU and 23 MiB more memory than the
buffered candidate. Relative to the original build the differences were
12.8% less CPU, 15.9% less memory and 34.1% less disk. These are single
observations. The old 4.766% reference came from concurrent runs and
should not be compared directly with these sequential samples. The
original build's two vCPU threads accounted for 29.4 CPU seconds over
322 seconds of this window. The main thread used about 0.75 seconds.

To try the limit on a fresh VM with the updated host, run
`VK8S_GOMAXPROCS=1 vk8s create demo --connect=false`. The host appends
a fixed assignment to the kernel command line for PID 1 to inherit.
An existing GOMAXPROCS assignment wins. Other values of the host
switch have no effect. Set it again for subsequent cold boots.
Restoring a running VM snapshot retains the saved environment.

The trial used the stage 0 export because a full host rebuild hit the
memory limit. The older CLI lacked the guest exec command used to
inspect individual daemon environments after sampling. The new host
path and loaded-cluster throughput still need live verification.
Keep this setting opt-in, especially on larger clusters.

A focused host check used the environment lookup and flag composition
from `Vk8s.vmm` with a printer in place of the VMM. Only the exact value
`1` appended `GOMAXPROCS=1`. The two-CPU flag, power-efficient workqueues
and THP policy were unchanged. All 109 CLI checks and the CLI kernel
verdict passed.

For the full proof check on this Mac, the following process-local
settings for Bend 2.0.40 kept peak resident memory near 2.1 GiB.
The check took 431 seconds. These settings affect the compiler only.

```sh
BUN_JSC_forceMiniVMMode=true BUN_JSC_miniVMHeapGrowthFactor=1.6 \
  BUN_JSC_numberOfGCMarkers=2 bend PROOF.bend
```

### Size-optimized build with local bend-vmm

A fresh run used vk8s bac068c and the local bend-vmm 4c07f9d. Both
host and guest were rebuilt. The earlier stripped CNI node image,
control-plane disk, Alpine kernel and sparse data template stayed
the same. Stage 0 was unmodified. With `VK8S_GOMAXPROCS=1` on the
host, the guest's `/proc/cmdline` contained `GOMAXPROCS=1`,
`transparent_hugepage=madvise` and `workqueue.power_efficient=1`.

| Ten-minute awake window | Original build | Size-optimized build | Reduction |
|---|---:|---:|---:|
| Physical footprint | 1,332 MiB | 1,091 MiB | 18.1% |
| CPU, one core | 9.555% | 8.210% | 14.1% |
| Allocated disk | 433.9 MiB | 279.1 MiB | 35.7% |

One sequential sample per build on December 12. The node became Ready
and CoreDNS rolled out in 32 seconds from the start of create. At the
end, /readyz succeeded and all three system pods were Running with
zero restarts. The 285,796 KiB total includes 176,500 KiB of fixed
files, 88,568 KiB in the layer store and 20,728 KiB of other state.
Several changes landed together, so this comparison cannot isolate
compiler effects or predict throughput under load. The local VMM
changes are outside the published pin.

The signed arm64 host occupied 6,484,240 bytes, 45.4% below the earlier
stripped build's 11,879,888 bytes. The base image shrank from 11,680 to
11,612 KiB. For the host, compiling all generated C at once exceeded
the local 12 GiB guard. Compiling three parts serially kept each clang
invocation below 3.1 GiB. The guest still compiled in one Zig invocation
at about 7.8 GiB. These peaks exclude the separate Bend emission step.

On this Mac the stock Bend executable exceeded the local memory guard
during C emission. For this trial a local adapter ran the installed
Bend 2.0.40 JavaScript compiler under Node with a 6,200 MiB old-space
limit. It reproduced the saved 75863d7 guest C byte for byte. The
adapter is local to the experiment. The build scripts use the normal
`bend` command. The scripted compact build reproduced the trial host
apart from its Mach-O UUID and ad hoc signature. The full Linux host
was not tested. Linux cross-build checks used the CLI suite as input
for both arm64 and amd64.

### Releasing unused executable pages

Two diagnostic boots used a private initramfs with a helper alongside
PID 1. Both used the size-optimized host, local VMM, two vCPUs and
`VK8S_GOMAXPROCS=1`. Each ran alone. The helper is absent from the
normal guest and the final ten-minute sample.

First, the helper alternated normal scheduling with CPU 0 affinity
for kine, kube-apiserver, kube-controller-manager and kube-scheduler.
It changed all 23 threads of these four services and left the other
processes alone. Over four 118-second host windows, CPU measured
8.203%, 9.347%, 8.144% and 6.728% of one core respectively. The
corresponding 121-second guest interrupt counts were 141,331,
106,004, 138,470 and 88,949. The CPU results were inconsistent, so
vk8s keeps normal CPU affinity.

Second, a helper used mincore to count resident pages of the guest
executables. SquashFS decompresses a block at a time even when a
daemon only needs one page of it. POSIX_FADV_DONTNEED on these files
reduced residency from 289,400 to 199,636 KiB immediately. Roughly
five minutes later 224,624 KiB were resident. Host physical footprint
went from 1,077 to 1,021 and then 1,027 MiB. CPU during those short
windows went from 7.728% to 12.084% and then 7.618%. A separate hint
on the backing block devices showed no additional benefit.

The rebuilt guest issues a single round of hints at supervisor tick
120. Only running services with executables under the guest binary
directory are eligible. The Linux effect requires a regular file on
a read-only mount and refuses final symlinks. The operations run one
at a time in the background. The pass skips container nodes. The
regular reclaim and refault guard continue unchanged.

| Ten-minute awake window | Before this pass | With this pass |
|---|---:|---:|
| Physical footprint | 1,091 MiB | 1,043 MiB |
| Guest Cached | 506,212 KiB | 458,440 KiB |
| CPU, one core | 8.210% | 7.616% |
| Allocated disk | 285,796 KiB | 285,708 KiB |

The host, VM settings, kernel and role assets were unchanged. The new
base image grew by 4 KiB. VMM RSS fell from 1,027,872 to 980,320 KiB
between seconds 130 and 146 after create. Each build has one sample.
The 48 MiB footprint difference agrees with the cache measurements.
The CPU and disk differences need repeated trials. After the new
sample, /readyz succeeded, all three system pods were Running with
zero restarts, and ten consecutive lists of /api/v1/pods succeeded.
These checks do not measure throughput under load.

### XZ role images

On December 12 we changed only the two attached role disks from
the 605654c run above. Each run used a fresh home, the same stripped
node binaries and the same control-plane binaries. Before boot we
compared the SquashFS listings and SHA-256 of every regular file
against the Zstd build. The host, base disk, kernel, data template
and initramfs were unchanged. We ran one VM at a time, waited two
minutes after the CoreDNS rollout and measured ten awake minutes.

| Build | Node KiB | Control plane KiB | Total allocated MiB | Physical MiB | CPU, one core | Ten pod lists |
|---|---:|---:|---:|---:|---:|---:|
| Original baseline | 98,056 | 74,084 | 433.9 | 1,332 | 9.555% | — |
| 605654c Zstd | 72,300 | 74,084 | 279.0 | 1,043 | 7.616% | 0.283 s |
| XZ 256 KiB | 57,432 | 58,444 | 249.4 | 1,045 | 8.291% | 1.220 s |
| XZ 1 MiB | 53,684 | 54,032 | 240.9 | 1,067 | 8.571% | 0.326 s |

Both XZ runs passed /readyz and ten consecutive lists of /api/v1/pods.
All three system pods were Running with zero restarts. The list times
include starting kubectl for each request. One trial per configuration
cannot establish a latency or CPU trend. The smallest disk saved
38.1 MiB over 605654c at a measured cost of 24 MiB physical memory
and 0.955 percentage points of one core. The two role disks alone
still use 105.2 MiB, above the 86.8 MiB target for the entire install.

Set `VK8S_ROLE_COMPRESSION=xz` or `VK8S_ROLE_COMPRESSION=xz-1m` when
running scripts/guest/build.sh. The common base always uses Zstd.
For these trials sqfstar 4.7.5 used one worker, the arm64 BCJ filter
and no fragments. A preliminary build with fragments enabled produced
an unreadable kubectl block. The check rejected that image offline.
For XZ, mksets.sh reads back each regular file with unsquashfs and
compares it with the source. It stages the full set before replacing
images one at a time. Allow space for both generations while rebuilding.

An offline rebuild of all six roles with `xz-1m` passed read-back.
The other four disks were gVisor (40,852 KiB), etcd (9,540 KiB),
classic (21,756 KiB) and images (84,272 KiB). They were excluded
from each single-node measurement. For both block sizes the rebuilt
node and control-plane disks matched the live samples byte for byte.

### Mapped executable pages

A temporary guest probe tested a one-time MADV_PAGEOUT on read-only
executable file mappings under /var/lib/vcluster/bin. It ran after
the normal tick 120 hints, between the first and second samples.
Each sample measured 118 seconds in one awake VM with Zstd role disks.
These short windows share a boot and are separate from the ten-minute
comparisons above.

| Window | Physical MiB | CPU, one core |
|---|---:|---:|
| Before | 986 | 7.186% |
| First after | 1,065 | 8.415% |
| Second after | 1,077 | 7.440% |
| Third after | 1,082 | 7.338% |

The API server's file PSS dropped from 43,076 KiB to 248 KiB and then
rebounded to 46,428 KiB by the next probe. Guest Cached went from
384,268 KiB just before the request to 482,796 KiB at the end. All
three system pods kept running and the readiness check passed. The
result gave no reason to evict mapped code. Only the earlier hints
for unused executable pages remain in the guest.

### Shared layer compression

We rebuilt the 28 layers in the four cached arm64 system image archives
from the v1.36.6 setup. Each decompressed tar matched its live layer
record's SHA-256 diffID. The writer was tests/layer_image.bend compiled
to C and built with clang -O1 on macOS. We timed one writer process
per tar, summing user and system CPU time and elapsed time over all
28 launches. Tar decompression, validation, networking and the VM are
outside these numbers. Each row gives medians of six runs in alternating
order. File sizes exclude layer records.

| Zstd level | SquashFS bytes | Writer CPU | Elapsed |
|---|---:|---:|---:|
| 1 | 90,578,944 | 1.280 s | 0.962 s |
| 2 | 88,317,952 | 1.302 s | 0.994 s |

Level 1 reproduced every live image byte for byte. With level 2 the
SHA-256 of each unsquashfs -pf stream matched the level 1 stream,
including data and metadata. Level 2 saved 2.16 MiB (2.5%). In a
separate libzstd check on a 128 KiB repeated input the compression
context grew from 549,912 to 648,216 bytes during the write. It is
released at the end of the file. The store can continue to read older
images. Savings apply to newly written Zstd layers. We have no new
whole-cluster measurements with this change.

On December 12 we compared levels 2 and 3 using the same 28 tars.
Level 2 reproduced the files in the 128 KiB XZ role trial below.
The role codec is independent of the shared layer codec. All 28
level 3 images had the same decoded pseudo-file SHA-256 as level 2.
Writer times are medians of six alternating trials per level. Reader
CPU is the median of eight runs per level of unsquashfs with one
worker and a 32 MiB cache, sending each pseudo-file to /dev/null.

| Zstd level | SquashFS bytes | Writer CPU | Elapsed write | Reader CPU |
|---|---:|---:|---:|---:|
| 2 | 88,317,952 | 1.310 s | 1.016 s | 0.322 s |
| 3 | 87,093,248 | 1.364 s | 1.053 s | 0.319 s |

We selected level 3 for new images. It saved 1.17 MiB. Reader times
were close. In a separate libzstd 1.6.0 test on 128 KiB chunks of
the uncompressed layer tars, peak ZSTD_sizeof_CCtx grew from 648,216
to 910,360 bytes. Level 4 saved a further 1.45 MiB in the writer but
used 1,565,720 bytes of context and took longer to decode the chunks.
Level 15 produced 75,767,808 bytes and consumed 13.576 seconds of
writer CPU in a single trial. These offline tests do not establish
a change in whole-cluster memory or CPU.

### Service timer slack experiment

Two fresh VMs ran sequentially with one build of the host and guest.
The experimental setting increased timer slack from 1 to 5 ms at
launch for kube-apiserver, kube-controller-manager, kube-scheduler,
kine and kubelet. A probe read the process timers from procfs and
confirmed that PID 1, containerd, the container shims and the system
pods kept 1 ms. Both runs used two vCPUs, 2 GiB and GOMAXPROCS=1.

| Ten-minute awake window | 1 ms | 5 ms |
|---|---:|---:|
| Physical footprint | 1,061 MiB | 1,072 MiB |
| CPU, one core | 8.150% | 8.518% |
| Median time for ten pod lists, five batches | 0.283 s | 0.270 s |

The short trials with temporary launchers had shown lower CPU at
5 ms. The rebuilt guest showed fewer context switches but higher
host CPU. In particular, PID 1 used 1.75 and 4.93 CPU seconds in
the windows around the first scheduled memory compaction. These
single runs cannot separate the effects. The timer setting stays
at 1 ms. No launcher or timer override ships.

### CNI plugin residency

We tested a writable overlay at /opt/cni/bin, using /sets/node/cni/bin
as the lower directory. Only Flannel wrote to the upper directory.
Each fresh two-vCPU 2 GiB VM ran alone, with the same size-optimized
host built from fe0a454 and local bend-vmm 4c07f9d, Zstd role images,
GOMAXPROCS=1 and sleep disabled. Measurements followed a two-minute
settling period after CoreDNS rollout. The second pair reversed the order
and added mincore checks to the guest probe in both builds.

| Ten awake minutes | Guest Shmem KiB | Physical MiB | CPU, one core | Allocated MiB |
|---|---:|---:|---:|---:|
| Overlay 1 | 7,372 | 1,037 | 8.175% | 276.4 |
| Copy 1 | 19,804 | 1,025 | 7.696% | 277.4 |
| Copy 2 | 19,808 | 1,022 | 7.540% | 276.6 |
| Overlay 2 | 7,376 | 1,065 | 7.925% | 277.4 |

In pair 2 the four copied plugins occupied 12,432 KiB of resident
memory. The overlay retained zero pages for those files. In all four
runs the node was Ready, the three system pods had zero restarts,
and a fresh pod using the cached Flannel image acquired an IPv4
address and resolved kubernetes.default.svc.cluster.local to 10.96.0.1.
Both overlay runs recorded higher host CPU and physical footprint.
We kept the original copy step.

### Role image read-back

A Zstd build with temporary service launchers and fragment packing
produced an unreadable kubectl block with sqfstar 4.7.5. We reproduced
the failure on the regular arm64 control-plane set with one worker
and a 32 MiB cache. Both failures were caught offline. The previously
installed control-plane image still passed the same read-back check.

All role builds now keep the final block with its file and compare
each decoded regular file against the original before installing any
set. This requires unsquashfs and adds build-time reads. The common
boot disk keeps fragment packing and the original 32 MiB cache.

Using the same cached arm64 input tree for all runs, we packed all
six sets without fragments and read them back. The table shows the
peak sum of process RSS sampled every 0.8 seconds and elapsed time.
Each combination ran once. The cache budget excludes codec workspaces.

| Zstd workers | sqfstar cache | Peak sampled KiB | Seconds |
|---|---:|---:|---:|
| 2 | 32 MiB | 67,136 | 52.7 |
| 2 | 8 MiB | 60,944 | 52.8 |
| 1 | 8 MiB | 54,688 | 98.8 |

All six images matched byte for byte across the three builds. For
the two disks used by an ordinary standalone VM, node grew from
72,300 to 72,304 KiB and control-plane remained 74,084 KiB. New
release builds need new role image hashes. The change saves build
memory and does not establish any reduction in running VM memory.

### Releasing compressed layer buffers, 2026-12-12

Linux cached compressed SquashFS data on the pack disk that backs
the read-only loop mounts. In a diagnostic VM, mincore on the loop
devices reported zero resident pages. Advising the loops at 210 s
left guest Buffers at 49,568 KiB by 720 s. In a second VM we used
LOOP_GET_STATUS64 to locate the same 28 ranges on the backing disk.
Advising those ranges at 210 s reduced their summed residency from
44,336 to 196 KiB. Buffers reached 6,604 KiB at 720 s.

PID 1 now uses the snapshotter's serial lookup at the end of the
existing VM-only asset pass at tick 120. It issues one best-effort
POSIX_FADV_DONTNEED covering the whole read-only pack. A passive
observer saw 43,600 KiB resident across 28 ranges at 105 s, zero at
135 s and 6,192 KiB at 720 s. Guest Buffers reached 7,796 KiB at
720 s. These counts describe the guest cache. They do not measure
the host memory returned by the VMM.

| Single ten-minute awake sample | Host physical MiB | One core | Allocated MiB |
|---|---:|---:|---:|
| Original baseline from above | 1,332 | 9.555% | 433.9 |
| 60107e3 assets, diagnostic on loops | 1,060 | 7.983% | 276.8 |
| Same build, diagnostic on backing ranges | 1,000 | 7.560% | 276.9 |
| Guest with whole-pack advice, passive observer | 1,003 | 7.826% | 276.6 |

The three new samples ran sequentially in fresh homes on the M5 Pro
with the same size-optimized host, bend-vmm 4c07f9d, Zstd role disks
without fragments, SQLite, two vCPUs, 2048 MiB, VK8S_GOMAXPROCS=1
and sleep disabled. Each private initramfs included a small probe.
Sampling began 120 s after CoreDNS rolled out. The host totals include
the VMM, image cache and layer server. Disk includes the host binary,
attached assets and isolated state. Compaction work varied between
boots. These single samples cannot isolate a CPU or disk benefit from
the advice. Cold reads can fetch released pages again.

All three runs passed /readyz and 30 API reads after sampling. A
fresh pod using the cached Flannel image acquired an IPv4 address
and resolved the Kubernetes service to 10.96.0.1. All three system
pods stayed Ready with zero restarts. The whole-pack run used 24.7%
less host physical memory, 18.1% less CPU and 36.2% less allocated
disk than the original baseline. The 80% target remains open.

### Smaller XZ role blocks, 2026-12-12

We repeated the whole-pack run with 128 KiB XZ role blocks, keeping
256 KiB read-ahead and the same observer. Both disks passed read-back
against the source tree. We also checked the decoded file hashes,
paths, modes, owners and timestamps against the Zstd build. Directory
encoding sizes differed. Node used 60,272 KiB and control-plane used
61,648 KiB. Total disk use fell from 276.6 to 253.4 MiB. Physical
memory rose from 1,003 to 1,017 MiB and CPU from 7.826% to 8.108% of
one core. A fresh pod got an IPv4 address and resolved the Kubernetes
service after 30 API reads. The three system pods had zero restarts.
We kept the existing role options. Both runs used Zstd level 2 for
the shared layers.

### CPU count and guest processes, 2026-12-12

Two fresh standalone VMs ran sequentially at fc4ca90 with the same
size-optimized host, local bend-vmm 4c07f9d, Zstd role disks, SQLite,
2048 MiB, VK8S_GOMAXPROCS=1 and VK8S_IDLE_SLEEP=0. Both boots used
a private initramfs with a procfs observer. Each host sample began
120 seconds after CoreDNS rolled out and lasted 600 seconds. The
layer store used 85,164 KiB in each home.

| vCPUs | Host physical MiB | One core | Allocated MiB | Median time for ten pod lists |
|---|---:|---:|---:|---:|
| 2 | 1,011 | 7.518% | 276.1 | 0.273 s |
| 1 | 1,008 | 6.025% | 275.5 | 0.275 s |

Each guest recorded process user and system ticks in /proc/PID/stat
at 165 and 725 seconds, a 560-second interval inside the host sample.
The table reports their deltas in seconds and the last proportional
set size from smaps_rollup in KiB. Process CPU excludes child
processes and hosting overhead.

| Process | 2 vCPUs CPU s | 1 vCPU CPU s | 2 vCPUs PSS KiB | 1 vCPU PSS KiB |
|---|---:|---:|---:|---:|
| kube-apiserver | 6.84 | 6.16 | 209,352 | 204,776 |
| kine | 5.33 | 4.91 | 35,188 | 34,988 |
| kubelet | 4.33 | 3.99 | 61,477 | 61,374 |
| kube-controller-manager | 2.43 | 2.29 | 71,648 | 71,412 |
| containerd | 1.83 | 1.59 | 39,561 | 40,738 |
| vk8s snapshotter | 1.17 | 1.01 | 7,980 | 8,137 |
| PID 1 | 0.64 | 0.60 | 4,435 | 4,068 |

Guest context switches fell from 848,733 to 727,649 and softirq
CPU time from 4.66 to 0.16 seconds. Both runs passed /readyz,
30 API reads and a fresh pod IPv4 and DNS check. The three system
pods showed zero restarts. Kubernetes reported one CPU on the
smaller node. The single observation of 19.9% lower host CPU comes
with half the node capacity. To try that tradeoff on a light workload,
use `VK8S_GOMAXPROCS=1 vk8s create demo --cpus 1 --memory 2048 --connect=false`.
The measurement also disabled automatic sleep.

### Snapshotter method dispatch

The pull timer and request handler now share one parsed RPC method
and the name used in logs. The lookup matches the suffix once after
checking the service path. A native benchmark cycled through Prepare,
Usage and Stat for 12,000 dispatches, checking the busy flag, method
and name. Across ten alternating runs per build with one Bend thread,
median process CPU fell from 12.57 ms to 3.79 ms. This excludes gRPC,
protobuf decoding, state lookups and disk IO. The stripped arm64
guest executable shrank from 10,383,816 to 10,381,928 bytes. The base
SquashFS image stayed at 11,616 KiB.

A final two-vCPU run used the rebuilt guest and the ordinary initramfs
without the observer. Other settings matched the CPU count trial.
The snapshotter logged 40 Prepare, 24 Mounts, 28 List and one Commit
call through the fresh pod check. The node was Ready, all three system
pods had zero restarts, /readyz and 30 API reads succeeded, and the pod
got an IPv4 address and resolved the Kubernetes service to 10.96.0.1.

| Ten-minute awake window | Original baseline | Rebuilt guest | Reduction |
|---|---:|---:|---:|
| Host physical memory | 1,332 MiB | 1,010 MiB | 24.2% |
| CPU, one core | 9.555% | 7.653% | 19.9% |
| Allocated disk | 433.9 MiB | 275.8 MiB | 36.4% |

The rebuilt guest includes the earlier footprint changes and uses
the opt-in Go scheduling limit. These are single measurements. The
two-vCPU trials before and after the dispatch change show no clear
reduction in whole-cluster CPU from that change.

### Read-ahead on pack loops, 2026-12-12

The loop devices serving container images had 2,560 KiB of read-ahead
even with the underlying read-only virtio disks capped at 256 KiB.
On a successful loop configuration for a pack range, the guest now
checks BLKRAGET and uses BLKRASET to lower a larger window to 256
sectors (128 KiB, one layer data block). A failed hint leaves the
configured loop usable. Whole-file loop mounts are unchanged.

Two fresh VMs ran sequentially, capped guest first, then 9f0bbe0.
Both used the same private initramfs with a passive observer, the
size-optimized host, local bend-vmm 4c07f9d, two vCPUs, 2048 MiB,
Zstd role images, SQLite, VK8S_GOMAXPROCS=1 and VK8S_IDLE_SLEEP=0.
Sampling started 120 seconds after CoreDNS rolled out. The observer
read sysfs for loops 0, 5, 15, 22 and 27 and measured file residency
with mincore on the three system pod executables. All five loops
showed the expected window. The writable disk stayed at 8,192 KiB.

| Ten-minute awake window | Control | Capped |
|---|---:|---:|
| Host physical memory | 1,034 MiB | 1,001 MiB |
| Host CPU, one core | 7.640% | 7.721% |
| Allocated disk | 276.4 MiB | 277.1 MiB |
| Median time for ten pod lists | 0.273 s | 0.280 s |
| Three executables at 135 s | 106,048 KiB | 74,520 KiB |
| Three executables at 725 s | 119,608 KiB | 85,924 KiB |

At 725 seconds, resident kube-proxy pages fell from 32,688 to 25,012
KiB, flanneld from 37,476 to 27,136 KiB and CoreDNS from 49,444 to
33,776 KiB. File residency and host physical memory overlap. They
cannot be added. Both clusters passed /readyz, 30 API reads and a
fresh pod IPv4 and DNS check. The three system pods had zero restarts.
These single samples show lower memory with slightly higher CPU and
disk. They do not measure throughput for large sequential reads.

Two earlier diagnostic VMs used a probe that advised unused executable
pages at 135 seconds. Most of the system pods' pages returned. Host
physical memory was 1,010 MiB with the usual 256 KiB virtio window
and 1,031 MiB with a 16 KiB window. Neither the probe nor the smaller
virtio window ships.

### Repeated hibernation with a fixed RAM offset, 2026-12-12

On macOS arm64, vk8s b85fc49 embedded two revisions of bend-vmm.
The control used 4c07f9d. The candidate used 61be8f9, which stores
RAM 64 KiB from the start of each private sleep file. This lets the
VMM reuse a clone when the machine state changes size across sleeps.
The paused VMM retains its device state. Regular snapshots still
contain the device state and use the original format.

Both runs used the size-optimized build, two vCPUs, 2048 MiB,
Kubernetes v1.36.6, SQLite, VK8S_GOMAXPROCS=1 and a fresh home. We
disabled automatic sleep, waited 128 seconds after rollout, ran
`vk8s pause` and confirmed hibernation on the control socket. Three
seconds after each pause, we measured allocated 512-byte blocks on
the open, unlinked RAM file with proc_pidfdinfo. We resumed, checked
/readyz, node readiness and system pod UIDs and restart counts, then
waited 38 seconds before pausing again.

| Cycle | 4c07f9d RAM file MiB | 61be8f9 RAM file MiB | 4c07f9d pause s | 61be8f9 pause s |
|---|---:|---:|---:|---:|
| 1 | 869.6 | 866.4 | 1.977 | 1.873 |
| 2 | 2,051.4 | 914.2 | 1.984 | 2.116 |
| 3 | 2,012.7 | 933.3 | 2.236 | 2.432 |

The new layout saved 55.4% and 53.6% of the sleep file on the second
and third pauses. This is one sequence per build. The saving depends
on how the guest changes between pauses. Both sequences passed every
wake check. The upstream hibernate-test.py also passed through
`vk8s vmm`, including checksum checks, a regular snapshot and restore
after hibernating, and a guest reboot with LAN enabled.

We separately tried reclaiming up to 256 MiB of guest file cache
during the pause handshake. In the fixed layout, the sleep files used
843.1, 893.8 and 877.1 MiB. The first /readyz after each resume took
210, 673 and 444 ms, compared with 55, 138 and 129 ms above. An
earlier probe with an extra three seconds between reclaim and pause
had reached 773.0 and 753.3 MiB on cycles two and three. We left this
reclaim out of the guest to avoid delaying wake.

#### Automatic wake through the API

A separate run used 61be8f9 with `--idle-sleep 45s` and the ordinary
guest. Each time the cluster slept, we summed the VMM, idle proxy,
image cache and layer server, then measured CPU over 25 seconds.
Visible disk includes the host binary, attached assets and isolated
home. The total also counts the unlinked file that du misses.
Wake time includes launching kubectl and receiving /readyz.

| Cycle | Physical MiB | CPU, one core | Visible MiB | RAM file MiB | Total MiB | Wake ms |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 48 | 0.120% | 360.1 | 897.4 | 1,257.5 | 69 |
| 2 | 49 | 0.040% | 360.2 | 979.7 | 1,339.9 | 185 |
| 3 | 49 | 0.080% | 360.3 | 908.6 | 1,268.9 | 188 |

The CPU counters have 10 ms precision. All three requests succeeded,
the node stayed Ready and system pods retained their identities and
restart counts. After the last wake a fresh pod acquired an IPv4
address and resolved the Kubernetes service. These are sleeping
samples and do not enter the awake comparison.

### Layer records and base image tools, 2026-12-12

The OCI digest validator checks length and lowercase hexadecimal digits
together, stopping after at most 64 digits. The layer parser takes the
remaining text directly from a successful field match. These changes
apply to the image store and to repeated snapshotter Usage requests.

On macOS arm64, a native Bend fixture generated and parsed 6,000
version 2 records. Each had chain, diff and parent digests, a varying
last-use counter, a size of 5,368,709,120 bytes and 70,000 inodes.
All parsed successfully. With one Bend thread, median process CPU
over ten alternating runs per build changed as follows.

| Clang flags | 5ccf696 | Single pass |
|---|---:|---:|
| -O1 | 38.87 ms | 33.90 ms |
| -Oz | 60.52 ms | 51.86 ms |

These times include fixture generation and exclude filesystem and
RPC work. They measure the parser in isolation.

We also removed 13 programs and two symlinks from the pinned Debian
root. The guest keeps ip, bridge, tc, ss and cpio. With the guest
executable held fixed within each pair, the Zstd base disk changed
from 11,616 to 11,072 KiB on arm64 and 12,152 to 11,644 KiB on
amd64. Both initramfs archives shrank by 2,560 bytes. We compared
decoded SquashFS and cpio entries on each architecture. Every
retained file had identical contents and permissions, including
the case-sensitive netfilter plugins.

For the live run we rebuilt the size-optimized host and guest with
these changes and local bend-vmm 61be8f9. One isolated arm64 VM used
two vCPUs, 2,048 MiB, Kubernetes v1.36.6, SQLite, Zstd role disks,
`VK8S_GOMAXPROCS=1` and `VK8S_IDLE_SLEEP=0`. The ordinary initramfs
had no procfs observer. After 120 seconds of settling from CoreDNS
rollout we measured CPU over 600 seconds and sampled memory and disk
at the end.

| Awake metric | Original build above | This run | Reduction |
|---|---:|---:|---:|
| Host physical footprint | 1,332 MiB | 948 MiB | 28.8% |
| CPU, one core | 9.555% | 7.556% | 20.9% |
| Allocated disk | 433.9 MiB | 275.6 MiB | 36.5% |

The isolated home took 106,236 KiB, including 85,164 KiB for shared
layers. The host executable and attached assets took 175,964 KiB.
The API returned ready, the node was Ready and the three system pods
had no restarts. Ten pod lists took 0.277 seconds at the median of
three batches. A new pod received an IPv4 address and resolved the
Kubernetes service. This comparison covers all changes since the
original build. The VMM and observer also differ from the earlier
loop read-ahead trial, so the numbers cannot isolate the effect of
the new parser on VM idle CPU or memory.

### Service CPU affinity, 2026-12-13

We tried grouping busy system services on one virtual CPU while keeping
two available for workloads. Each trial used one fresh macOS arm64 VM,
two vCPUs, 2,048 MiB, Kubernetes v1.36.6, SQLite, Zstd role disks,
`VK8S_GOMAXPROCS=1` and `VK8S_IDLE_SLEEP=0`. The builds used the small
host and guest options and local bend-vmm 61be8f9.

#### Choosing services

A temporary guest probe switched the CPU masks of running threads in
four successive 150-second idle windows. It allowed both CPUs in the
first and last windows and only CPU 0 in the middle two. The probe
checked each mask after setting it. Each row used a separate boot of
77226e3. The numbers are percentages of one host core.

| Selected services | Both | CPU 0 | CPU 0 | Both |
|---|---:|---:|---:|---:|
| API server, controller manager, scheduler, kubelet and kine | 7.360 | 6.606 | 6.446 | 7.553 |
| Same group without the API server | 7.173 | 7.093 | 7.106 | 7.240 |
| Only API server and kine | 7.293 | 7.000 | 7.033 | 7.533 |

The five-service trial showed the largest CPU reduction. Two batches
of ten pod lists took over a second with the five services pinned.
The two-service trial also saw slow requests after restoring the full
mask. The trials do not establish the cause. The VMM reported only
MMIO exits during the sampled windows. Exit counts varied even
between windows with the same mask.

#### Cold boots with and without pinning

The guest now applies the optional mask when PID 1 starts or restarts
a selected service. A temporary thread calls sched_setaffinity and
posix_spawn, then exits. PID 1 and subsequent unrelated children keep
their original masks. Failure to create the thread or set its mask
allows the service to start without the requested placement.

Two fresh homes used identical binaries and an ordinary initramfs,
first with `VK8S_PIN_SERVICES=1` and then with it unset. After a
120-second delay from CoreDNS rollout we measured four 150-second
idle windows. After each window we checked /readyz and timed 30 pod
lists via kubectl. These checks fall outside the idle samples. The
table uses mean CPU for the VMM, image cache and layer server, host
physical memory and allocated disk at the end of window four, and
latencies across 120 requests per boot.

| Service pinning | CPU, one core | Physical MiB | Disk MiB | Median ms | p95 ms | Max ms |
|---|---:|---:|---:|---:|---:|---:|
| Off | 7.520% | 953 | 274.8 | 27 | 35 | 303 |
| On | 6.460% | 980 | 275.2 | 27 | 32 | 356 |

Pinning saved 14.1% of idle CPU in this pair. Memory was 27 MiB
higher at the end of the pinned run. The two sets of fixed files
each took 175,964 KiB. The isolated homes differed by 368 KiB.
Each run had two pod lists over 100 ms. These are single runs with
periodic reads. They do not measure throughput under load or replace
the continuous ten-minute measurements above.

A diagnostic pod with hostPID read the CPU masks of all threads of
the five services, containerd and PID 1. Only the selected services
had CPU 0 alone, and only in the pinned run. A separate ordinary pod
had CPUs 0 and 1, received an IPv4 address and resolved the Kubernetes
service in both boots. All three system pods retained zero restarts.

### Guest cache and 64 KiB XZ blocks, 2026-12-13

We used a8d6ecc with the small build, local bend-vmm 61be8f9, two
vCPUs, 2,048 MiB, Kubernetes v1.36.6 and SQLite. The standalone
arm64 VMs ran sequentially in fresh homes with `VK8S_GOMAXPROCS=1`,
automatic sleep disabled and service pinning off. Each run settled for
120 seconds after CoreDNS rollout. We measured host CPU for 600 seconds
and sampled memory and disk at the end. Guest counters come from
/proc/meminfo after the sample. The final column is the median time
for ten kubectl pod lists across three batches.

| Change from control | Host physical MiB | One core | Allocated MiB | Cached KiB | Buffers KiB | Ten lists s |
|---|---:|---:|---:|---:|---:|---:|
| Control, Zstd 256 KiB | 957 | 7.501% | 274.9 | 397,820 | 13,188 | 0.270 |
| Hint unused add-on pages | 984 | 7.488% | 275.2 | 387,864 | 18,340 | 0.270 |
| No read-ahead on read-only virtio disks | 959 | 7.720% | 275.3 | 391,032 | 8,228 | 0.281 |
| No read-ahead on layer loops | 977 | 7.495% | 275.6 | 391,372 | 8,156 | 0.282 |
| XZ 64 KiB role disks | 971 | 7.645% | 258.8 | 411,892 | 11,780 | 0.270 |

All five passed /readyz, node readiness and a fresh pod IPv4 and DNS
check. The three system pods had zero restarts. These are single runs.
The change in guest cache alone did not predict host memory use.

A separate probe advised the read-only SquashFS binaries for CoreDNS,
Flannel and kube-proxy at 293 seconds using POSIX_FADV_DONTNEED.
Their summed residency fell from 79,524 to 53,660 KiB immediately,
then rose to 55,952 KiB after 110 seconds and 66,884 KiB after 385
seconds. The full trial above issued the hint at supervisor tick 120
alongside the existing daemon hints. Neither this extra hint nor the
two zero read-ahead experiments lowered host memory in the comparison.
We kept the existing guest policy.

For the disk experiment we compared decoded paths, modes, owners,
timestamps, sizes and file hashes with the Zstd build. The 64 KiB
XZ node and control-plane disks used 63,948 and 65,700 KiB, down
from 72,304 and 74,084 KiB. Smaller blocks bound the data decompressed
per block at the cost of a larger disk than the other XZ modes.
The normal guest build still uses Zstd. Select the smaller XZ block
size with `VK8S_ROLE_COMPRESSION=xz-64k` during the guest build.
Raising Zstd from level 19 to 22 in an offline trial saved only
4 KiB per disk, so the Zstd level stays at 19.

## Layer metadata writer, 2026-12-13

The SquashFS writer counts the bytes in each metadata table once and
subtracts 8192 after each full block. Previously it recounted the
remaining suffix for every block header. It also builds just the selected
inode layout and skips block-list lookups for empty files and other
inode types without data.

These are isolated macOS arm64 measurements of the native
`tests/layer_image.bend` writer against e1a98fc. Both used Clang
`-O1`, one Bend thread and the default Zstd path. Each pair alternated
which binary ran first. CPU is median child user plus system time.
For the system layers each sample sums 28 processes and takes the
largest child peak RSS. The table reports the median of those peaks.

| Input | Pairs | CPU before → after (s) | Peak RSS before → after (MiB) | Output bytes |
| --- | ---: | ---: | ---: | ---: |
| 28 distinct v1.36.6 system layers | 8 | 1.361 → 1.353 | 18.05 → 18.05 | 87,093,248 |
| 32,000-entry tar | 5 | 2.696 → 2.372 | 112.77 → 112.78 | 1,609,728 |

The synthetic USTAR archive contains 8,000 directories named d0 through
d7999, each followed by an empty file named empty, a file f with 100
lowercase x bytes and a symlink link pointing to f. Every image matched
the previous writer byte for byte. The large fixture used 12% less CPU.
The system layers showed little change. These measurements cover image
creation only and give no evidence of lower steady-state VM usage.

## One vCPU with the watch cache off, 2026-12-13

We reused the small a8d6ecc binary with bend-vmm 61be8f9 and the
64 KiB XZ role assets from the guest cache trial. The runs used fresh
homes, one VM at a time, SQLite, Kubernetes v1.36.6, GOMAXPROCS=1
and no idle sleep. We waited two minutes after CoreDNS rolled out
and measured ten minutes of awake idle time.

| Configuration | Host physical MiB | One core | Allocated MiB | Median of three batches of ten pod lists |
| --- | ---: | ---: | ---: | ---: |
| 2 vCPUs, 2048 MiB, default watch cache | 971 | 7.645% | 258.8 | 0.270 s |
| 1 vCPU, 1536 MiB, watch cache off | 937 | 5.148% | 258.4 | 0.279 s |

The second run used 29.7% less memory, 46.1% less CPU and 40.4% less
disk than the original 1,332 MiB, 9.555% and 433.9 MiB baseline.
It provides half the vCPUs and three quarters of the guest RAM.
We changed several settings together and ran each configuration once.
The result gives no estimate of savings at equal capacity. Earlier
[large LIST trials](footprint-control-plane.md) found slower responses
and more storage queries with the watch cache off.

Node readiness and CoreDNS rollout completed in 37 seconds. The API
reported one CPU, with zero watch cache initializations. After sampling,
the guest had 577,732 KiB available. The private home occupied
105,424 KiB and the executable and assets another 159,224 KiB.
The three system pods showed zero restarts. Both readiness probes
succeeded. A fresh pod got an IPv4 address and resolved the Kubernetes
service to 10.96.0.1. Cleanup left no test processes.

For follow-up runs, the macOS benchmark accepts the same runtime
settings as a separate profile. Use a fresh isolated home and point
VK8S_BIN and VK8S_ASSETS at the intended executable and guest build.
The asset codec is fixed at build time. The benchmark includes
additional cold and warm nginx checks after the idle window.

```sh
scripts/isolated.sh --home "$(mktemp -d)" scripts/bench/lightest.sh vk8s-low-idle 2 10
```

Set CPUS and MEM_MIB to the same values for both profiles when
comparing with the ordinary vk8s benchmark at matched capacity.

## Host allocator and guest memory trials, 2026-12-13

The layer filler now asks macOS to return unused malloc pages after
each scheduled garbage collection round. The first round runs after
one minute and subsequent rounds run hourly. An IO worker calls
`malloc_zone_pressure_relief(NULL, 0)`. This adds no timer or work to
individual image pulls. Other platforms and the JavaScript interpreter
skip the hint.

After cold boots in fresh homes, we read the layer service's physical
footprint with macOS `footprint`. The amount available to release
varied. In the first trial the service released one 4,224 KiB large
allocation. In the next two, its large allocations were already near
4,224 KiB before the sweep and we saw no further reduction.

| Layer service | At CoreDNS rollout | After the first round |
| --- | ---: | ---: |
| Initial trial | 33 MiB | 29 MiB |
| Layer service only, run 1 | 27 MiB | 27 MiB |
| Layer service only, run 2 | 25 MiB | 25 MiB |

The initial trial also asked the registry mirror to release memory
after its own sweeps. Its footprint stayed at 13 MiB. We removed that
call and retested the layer service alone. Both shorter runs checked
readiness, 30 pod lists, new pod IPv4 and DNS after the sweep.

### Ten-minute awake measurements

All boots used the small macOS arm64 host, bend-vmm 61be8f9, two
vCPUs, 2048 MiB, SQLite, GOMAXPROCS=1 and Zstd role disks. We waited
two minutes after rollout and disabled automatic sleep. The control
used 07667f7. Each row represents one boot on its own.

| Trial | Physical MiB | CPU, one core | Allocated MiB | Guest Cached KiB | Median time for ten pod lists |
| --- | ---: | ---: | ---: | ---: | ---: |
| Control | 961 | 7.473% | 273.7 | 398,592 | 0.282 s |
| Guest fault_around_bytes reduced from 65536 to 4096 | 978 | 8.018% | 273.7 | 369,736 | 0.274 s |
| Initial allocator trial including mirror | 943 | 7.506% | 274.0 | 394,584 | 0.282 s |

The smaller mapping window reduced guest cache while host memory and
CPU rose. We kept the kernel default. The allocator trial's overall
18 MiB difference exceeds the measured reduction in the layer service
and includes variation between boots. The two shorter runs above
give no evidence of a consistent whole-cluster saving.

### Compressed guest swap

A separate private initramfs enabled a 256 MiB Zstd zram device
inside one guest after the first 150-second idle window. It requested
192 MiB of anonymous reclaim once with `swappiness=max`. Immediately
afterward zram held 190,840,832 original bytes in 37,896,192 bytes
of memory. By the next probe, 36,157 of 47,301 swapped-out pages
had been read back. Host physical memory went from 954 MiB before
the request to 993, 996 and 996 MiB at the ends of the next three
150-second windows. CPU went from 7.333% to 8.013%, 7.533% and
7.453% of one core. We left compressed swap out of the guest.

## Common guest disk, 2026-12-13

The base disk carries PID 1, shared libraries, kernel modules and
guest tools. Set `VK8S_BASE_COMPRESSION` at guest build time to change
its codec. The role images use their own setting. The default Zstd
image matched the original byte for byte. Every XZ base image is
decoded before replacement so a read failure leaves the prior file
intact.

| Base codec | Block size | base.img KiB | Saving vs default |
| --- | ---: | ---: | ---: |
| zstd | 256 KiB | 11,072 | — |
| xz-64k | 64 KiB | 9,944 | 10.2% |
| xz | 256 KiB | 9,184 | 17.1% |
| xz-1m | 1 MiB | 8,720 | 21.2% |

We packed the same 43,580 KiB guest tar twice per codec with one
sqfstar worker and the arm64 BCJ filter for XZ. Each pair matched
byte for byte. The initramfs was unchanged. All four decoded
`unsquashfs -pf` exports including metadata had SHA-256
`855d5a058d759db00542fc0e4de3ad9ee76039b07fe0cd9af70b6e06e7165aa2`.
The second builds including packing and verification took 4.15,
7.59, 7.83 and 8.30 seconds in table order.

One fresh macOS arm64 boot used the 256 KiB XZ base, Zstd role disks,
the small 643df3b host build with bend-vmm 61be8f9, two vCPUs, 2048 MiB,
SQLite, Kubernetes v1.36.6, GOMAXPROCS=1 and sleep disabled. Node
readiness and CoreDNS rollout took 32 seconds. After two minutes to
settle, a ten-minute idle sample used 7.413% of one core. Host physical
memory ended at 969 MiB and allocated disk at 278,772 KiB (272.2 MiB).
Three batches of ten pod lists took 0.280, 0.272 and 0.277 seconds.
The readiness endpoint passed and a new pod obtained IPv4 and resolved
the Kubernetes service. All three system pods showed zero restarts.

Only the 256 KiB XZ base received a live check. The savings in the
table apply to the base image alone. This trial establishes no
steady-state CPU or memory improvement.

## Snapshot Usage, 2026-12-13

For a shared committed snapshot the guest builds a single validated
record path in the configured store. It skips construction of the
local writable directory path. A native macOS arm64 test compared
ae9a3de with this change using Clang -Oz and one Bend thread. Each
process ran 10,000 lookups against one snapshot, checked the store
prefix, parsed an in-memory record and summed the returned inode
counts to 700,000,000. Ten pairs alternated execution order. Median
process CPU time fell from 87.70 to 66.47 ms (24.2%). This excludes
file reads and gRPC.

A fresh VM used the small 643df3b host with bend-vmm 61be8f9, the
updated guest, 256 KiB XZ base, 64 KiB XZ roles and Zstd level 4
shared layers. The monolithic guest compile hit the host memory
reserve. For this trial we compiled three parts serially with Zig
-Oz using the macOS build splitter. Peak compiler RSS was 2.64 GiB.
The resulting executable was 11,830,592 bytes, compared with
10,382,072 for the previous guest. The split was local to the trial.

We used Kubernetes v1.36.6, SQLite, one vCPU, 1536 MiB guest RAM,
GOMAXPROCS=1, watch cache off and sleep disabled. CoreDNS rolled out
37 seconds after starting create. After a two-minute settling period
we sampled ten minutes awake, including the VMM and both host services.
The reference is the sequential December 12 original build run.

| Metric | Original | This trial | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Host physical memory | 1,332 MiB | 948 MiB | 28.8% | 266.4 MiB |
| CPU as a share of one core | 9.555% | 5.188% | 45.7% | 1.911% |
| Allocated disk | 433.9 MiB | 255.5 MiB | 41.1% | 86.8 MiB |

The trial halves vCPU capacity and reduces configured RAM by 25%.
It combines several changes. The previous one-vCPU trial with the
watch cache off used slightly less CPU and memory. These samples
cannot establish a cluster-wide CPU benefit from the lookup change.

The isolated home used 103,920 KiB and the executable and assets
another 157,692 KiB. The two compressed role disks alone occupied
129,648 KiB (126.6 MiB). Guest AnonPages reached 335,200 KiB.

Three batches of ten pod lists took 0.286, 0.284 and 0.341 seconds.
All system pods showed zero restarts. A fresh pod got IPv4 and
resolved the Kubernetes service. For a committed shared chain
starting with 09d44280, `ctr snapshots --snapshotter bend usage -b`
reported zero bytes and nine inodes, matching the store record.
The API remained ready and cleanup left no test processes.

## One vCPU with 1 MiB role blocks, 2026-12-13

We rebuilt the macOS arm64 host at d966711 with the new mirror and
local bend-vmm 48ea405. We reused the guest executable, base disk,
initramfs, kernel and data template from the snapshot Usage trial.
We switched the node and control-plane disks to the existing 1 MiB
XZ builds. We compared the directory and file listings, ignoring
directory lengths, and the SHA-256 of every decoded regular file
against the 64 KiB XZ pair. All matched.

The following settings select the build variants. The local build
also ran the installed Bend compiler under Node to limit memory use
and used the split guest compilation described above. The standard
build scripts compile the guest as one unit.

| Setting | Value |
| --- | --- |
| VK8S_SMALL_BUILD | 1 |
| VK8S_LOCAL_VMM | ../bend-vmm |
| VK8S_BASE_COMPRESSION | xz |
| VK8S_ROLE_COMPRESSION | xz-1m |
| SQFSTAR_PROCESSORS | 1 |

The live run used one fresh VM, one vCPU, 1536 MiB RAM, Kubernetes
v1.36.6, SQLite, VK8S_GOMAXPROCS=1, VK8S_IDLE_SLEEP=0 and
`docs/examples/low-idle-cpu.yaml`. CoreDNS rolled out in 37 seconds.
After two minutes to settle, we measured ten awake minutes.

| Metric | Original build | Prior 64 KiB trial | This trial | Reduction from original |
| --- | ---: | ---: | ---: | ---: |
| Host physical memory | 1,332 MiB | 948 MiB | 971 MiB | 27.1% |
| CPU as a share of one core | 9.555% | 5.188% | 5.356% | 43.9% |
| Allocated disk | 433.9 MiB | 255.5 MiB | 234.2 MiB | 46.0% |

The isolated home used 104,040 KiB and the executable and attached
assets used 135,760 KiB. Of these, the two role disks used 107,716
KiB (105.2 MiB), still above the entire 86.8 MiB disk target.
The original VM had twice the CPUs and 512 MiB more configured RAM.
The two one-vCPU trials changed the host and the block size together.
They cannot isolate the effect of the VMM or mirror changes.

Three batches of ten pod lists took 0.311, 0.275 and 0.272 seconds.
The API was ready, all three system pods showed zero restarts,
and a new pod obtained IPv4 and resolved the Kubernetes service.
A shared snapshot reported zero bytes and nine inodes, matching its
record. Cleanup left no test processes.

### Host RAM remaps

On macOS the VMM periodically remaps pages written by the host to
remove a duplicate memory charge. If the balloon already replaced
those pages, 48ea405 clears the corresponding marks. A failed
replacement preserves the marks. A subsequent write sets them again.

An offline arm64 harness used real mmap and mach_vm_remap calls
with the hypervisor map and unmap calls stubbed. In each of 100
rounds it wrote 256 alternate 16 KiB pages of an 8 MiB buffer,
replaced a subset and ran the cleanup. Median process CPU times
over nine alternating pairs include writes, replacements and cleanup.

| Fraction replaced | Remaps per round before → after | 61be8f9 ms | 48ea405 ms |
| --- | ---: | ---: | ---: |
| None | 256 → 256 | 32.236 | 32.559 |
| One quarter | 256 → 192 | 38.274 | 34.106 |
| All | 256 → 0 | 51.507 | 40.654 |

The harness uses separated pages. Contiguous pages can share a remap.
The live trial did not measure how often replacement preceded cleanup.

## Balloon page buffers and guest refaults, 2026-12-13

### Processing a buffer

Local bend-vmm 6c88a1d consumes a four-byte page number in one
step. Previously each step also counted the remaining bytes. The
new code combines consecutive masks for the same 16 KiB block
before sorting. A strictly increasing list of blocks needs no sort
or further merging. The VMM constructs a release range only for a
complete block. Refilling an older snapshot still accepts unordered
masks.

We built the pure Bend buffer operations with Clang -Oz for macOS
arm64 and used one Bend thread. Each iteration decoded a 1,024-byte
buffer, inflated and deflated the balloon and counted the released
blocks and remaining pages. Each input held 256 page numbers.
Times are median process CPU over nine alternating runs per build.
These exclude guest exits, host memory remaps and virtqueue IO.

| Page numbers | Iterations | 48ea405 ms | 6c88a1d ms | Reduction |
| --- | ---: | ---: | ---: | ---: |
| Consecutive from 1,024 | 512 | 310.634 | 22.371 | 92.8% |
| From 1,024 in steps of 15,485,863 | 512 | 320.587 | 31.350 | 90.2% |
| Every other page after 8,192 partial blocks | 64 | 126.594 | 75.302 | 40.5% |

### Reclaim during the backoff period

We ran two fresh VMs sequentially on macOS, each using vk8s d966711
with the same one-vCPU settings and 1 MiB XZ role images as above.
The host builds used the two local VMM revisions. The same private
initramfs in each trial added a probe. We waited two minutes after
CoreDNS rolled out. The probe recorded guest counters before each
150-second window. Each window started five seconds after the probe
finished. We checked readiness and timed three batches of ten pod
lists after each window. Just before window three the probe requested
`64M swappiness=0` once through the guest root cgroup's memory.reclaim.
Regular PID 1 maintenance continued.

| Window | CPU 48ea405 | CPU 6c88a1d | Physical MiB 48ea405 | Physical MiB 6c88a1d |
| --- | ---: | ---: | ---: | ---: |
| 1 | 5.633% | 5.286% | 938 | 924 |
| 2 | 5.740% | 5.946% | 972 | 975 |
| 3 | 6.386% | 6.826% | 957 | 953 |
| 4 | 5.466% | 5.406% | 964 | 957 |

CPU is a percentage of one core. Including the gaps, probes and API
checks from the first to the final probe, the VMM and host services
used 41.33 and 41.84 CPU seconds respectively. The two boots saw
different compaction activity. Before window three the guest
compact_isolated counters were 2,302 and 18,374. This pair gives
no evidence of an overall idle CPU benefit from the faster decoder.

The extra reclaim took 16,379 and 16,385 file pages. By the last
probe about 315 seconds later, workingset_refault_file had risen by
5,885 and 5,132 respectively. Host physical memory went from 974 to
964 MiB and from 978 to 958 MiB over those intervals. Both recorded
higher CPU in the first window after reclaim. Keep the existing
backoff. No extra reclaim or probe ships.

Both boots passed readiness, shared snapshot Usage, fresh pod IPv4
and DNS checks. The system pods kept zero restarts. No guest OOM
kills were recorded. Both cleanups left no test processes.

A separate small macOS host build of c9687e7 with 6c88a1d passed
code-signature verification. With the local Node compiler shim the
6,200 MiB JavaScript heap was too small for this combination. A
6,496 MiB heap completed under the same 7,200 MiB process limit at
6,775,856 KiB peak RSS. The live comparison used d966711 for both
builds to isolate the VMM change.

## Go heap growth trials, 2026-12-13

We reused the host executable and VM settings from the one-vCPU,
1 MiB role block trial above. The two private guest builds changed
the GOGC value at the daemon launcher and kept each GOMEMLIMIT.
We repacked the base disk and checked the guest executable against
the decoded file. Each VM ran alone in a fresh home. After CoreDNS
rolled out, we waited two minutes and measured ten awake minutes.

| GOGC | Host physical MiB | CPU, one core | Guest AnonPages KiB | Guest Cached KiB | Allocated MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| 50, earlier control | 971 | 5.356% | 335,624 | 420,640 | 234.2 |
| 25 | 954 | 6.023% | 308,252 | 417,708 | 234.0 |
| 100 | 998 | 5.488% | 366,256 | 413,880 | 234.0 |

The 25 build replaced GOGC=50 in the launch arguments. The test pod
lacked permission to confirm the setting through /proc/PID/environ.
For the 100 build we instead logged just the GOGC field in the
environment passed to spawn. All six launches reported GOGC=100.
The plan applies this setting to the API server, controller manager,
scheduler, kubelet, containerd and kine on the SQLite profile.

With 25 we saw 17 MiB less host memory at the cost of 0.667 percentage
points of CPU. With 100 both metrics were higher than the earlier
control. These are single samples. The small allocation differences
include mutable cluster state. Keep GOGC=50. Neither probe ships.

Both builds passed readiness, 30 pod lists, new pod IPv4 and service
DNS, and shared snapshot Usage (zero bytes and nine inodes). All
three system pods showed zero restarts. Cleanup left no test processes.

### Duplicate blocks in the role files

We read the local v1.36.6 node and control-plane inputs listed in
scripts/guest/sets.txt, following file links and restarting alignment
at each file. Across 645,506,580 input bytes, we counted each nonzero
chunk after its first SHA-256 occurrence, including short tails.

| Chunk size | Repeated bytes | Repeated across roles | All-zero bytes |
| --- | ---: | ---: | ---: |
| 4 KiB | 242,474 | 127,786 | 1,744,896 |
| 128 KiB | 324 | 324 | 0 |

At 4 KiB less than 0.04% of the raw input repeated outside zero
blocks. An index for sharing these aligned chunks would have very
little to recover. This check says nothing about sequences at
different offsets or savings from a shared executable.

## ARM64 XZ shared layers, 2026-12-13

Two sequential cold boots used the same signed macOS arm64 host
built with local bend-vmm 6c88a1d and the same guest assets as the
one-vCPU, 1 MiB role block trial. Each ran alone with a fresh home,
1,536 MiB of guest RAM, GOMAXPROCS=1, SQLite, the watch cache off
and idle sleep disabled. We ran XZ first. We set
`VK8S_LAYER_COMPRESSION=xz-arm64` for that run only. The 28
SquashFS superblocks all named XZ in that home and Zstd in the
control home. The host binary occupied 6,336 KiB in both runs.

| Metric | Default Zstd 4 | ARM64 XZ |
| --- | ---: | ---: |
| Create through CoreDNS rollout and pod listing | 35 s | 41 s |
| Layer store allocated | 83,680 KiB | 66,488 KiB |
| Total allocated | 234.1 MiB | 217.4 MiB |
| Physical memory | 973 MiB | 958 MiB |
| CPU as a share of one core | 5.680% | 5.936% |
| Median of three batches of ten pod lists | 0.270 s | 0.276 s |

We waited two minutes after rollout and measured ten awake minutes.
Both runs passed readiness, all 30 pod lists, new pod IPv4 and DNS
and shared snapshot Usage. The three system pods had zero restarts.
Cleanup left no test processes.

These single samples show the disk saving. The CPU and memory
differences need repeated runs to establish a trend. The XZ result
used 49.9% less disk, 28.1% less physical memory and 37.9% less CPU
than the original baseline. The baseline had twice the CPUs and
512 MiB more configured RAM. The node and control-plane disks alone
still exceed the 86.8 MiB total target.

See [writer measurements and kernel requirements](layers-compress.md#arm64-xz-layers)
before enabling this for a shared home.
