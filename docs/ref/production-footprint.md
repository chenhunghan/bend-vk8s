# Production defaults on macOS arm64, 2026-12-15

## Default host with the published v1.36.6-0c159773 guest

| Metric | Baseline mean at 75863d7 | Previous run | Current run | Reduction from baseline | 80% target |
| --- | ---: | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,059 | 1,055 | 20.0% | 263.7 |
| CPU, % of one core | 8.7595 | 4.201 | 3.996 | 54.4% | 1.7519 |
| Allocated disk, MiB | 439.14 | 305.68 | 306.22 | 30.3% | 87.83 |

We built and signed the host at `4740304` with the free-page reporting
change. Its SHA-256 was
`9abb9ae3c59c510406be1db5bd36991bbc55627443e389891ba8a67f0d17df5a`.
With a fresh home and isolated ports, `vk8s create one` downloaded the
published guest and OpenSSL. All three system pods were ready after
49 seconds. The command line showed two vCPUs, 2,048 MiB, one Go
execution slot per process and `--balloon free-page-reporting`.

After two minutes to settle we sampled all four processes from 05:39:42
to 05:49:42 EET with automatic sleep enabled. We divided the change
in summed CPU seconds by 600 and summed macOS physical footprint at
the end. The home occupied 308,756 KiB and the executable 4,816 KiB.
The guest reported order 2, zero ballooned pages and 1,042,040 KiB
free. All three system pods had zero restarts. Watch replay, 300
ConfigMap creates and the final readiness check passed. The two
ordinary list batches had medians of 28.58 and 28.31 ms.

The changes from the previous production run are small. One run per
build cannot establish a CPU or memory improvement. Disk rose 0.54 MiB.
The next guest's packaging changes are excluded from this table.

### ARM64 release kernel diagnostic

Packing the same Alpine kernel for a future release reduced the
installed Image from 10,424,832 to 7,569,196 bytes (2.72 MiB, 27.4%).
The two compressed release archives were 10,342,558 and 7,570,606
bytes. Both kernels expanded to the same 36,306,944 bytes with
SHA-256 `a81de3107a2319246fc1de458264891ab7412912607158eb0ff55e8daf32be68`.
The original EFI file remains in the guest build directory.

On macOS ARM64, a locally staged `v1.36.6-2f986adf` host booted each
format through `vk8s vmm` with 256 MiB, one vCPU, no disks and the
bend-vmm test initramfs. Both printed `BEND-VMM-BOOT-OK` and powered
off with status zero. The guard observed 60,032 KiB and 64,208 KiB
peak physical footprint respectively. Each test took 0.43 seconds,
so short-lived peaks may be missed. These are boot checks only.
The production table still uses the published EFI kernel.

### Smaller ARM64 kernel decoder dictionary, 2026-12-16

The release packer now uses a 2 MiB XZ dictionary. The LZMA2 literal
model distinguishes the four byte positions of an ARM64 instruction
with `lp=2` and uses two bits of the previous byte with `lc=2`.
The original stream used a 4 MiB dictionary and `lp=0, lc=3`.
Both use preset 6, CRC32 and no branch filter. The new packer also
checks the decoded bytes with a 3 MiB decoder memory limit.

On macOS ARM64 we compiled the loader from bend-vmm `44883f8` with
a test RAM buffer and timed `hvf_load_run` in a fresh child per load.
We touched the 36,306,944-byte destination before timing and checked
the Linux SHA-256 and trailing guard bytes afterward. These are medians
of 16 samples per stream, reversing order on alternate rounds.

| Dictionary and literal settings | Image bytes | Peak process RSS, MiB | Decode CPU, ms |
| --- | ---: | ---: | ---: |
| 4 MiB, original | 7,569,196 | 52.74 | 235.03 |
| 2 MiB, new | 7,513,216 | 50.68 | 241.36 |
| 3 MiB, new | 7,489,628 | 51.67 | 240.75 |
| 2 MiB, new with extreme preset | 7,520,524 | 50.70 | 244.07 |

The 2 MiB setting saves 55,980 installed bytes and about 2 MiB of
peak process RSS for an extra 6.3 ms of CPU per boot. Peak RSS includes
the test harness. These figures do not measure awake idle CPU or
steady-state VM memory.

The signed Darwin ARM64 host from `v1.36.6-79e29ef3` booted both the
original and selected streams through `vk8s vmm` with 256 MiB, one
vCPU, no disks and the bend-vmm test initramfs. Both emitted
`BEND-VMM-BOOT-OK` and shut down with status zero.

### Balloon fragmentation diagnostic

Two separate boots used the same staged ARM64 guest and a hostPID
observer. With one boot we requested a zero target over that test
VM's control socket before automatic inflation began. Both boots kept
Linux free-page reporting active. We sampled `/proc/kpageflags` across
guest RAM, counting pages flagged offline in groups of four consecutive
4 KiB pages. The offline count matched the balloon in `/proc/meminfo`.
macOS can release a 16 KiB block only when all four pages are available.

| At about 220 seconds | Auto | Zero target |
| --- | ---: | ---: |
| Guest MiB in use excluding free and balloon | 536.8 | 538.6 |
| Balloon MiB in partially ballooned blocks | 38.3 | 0 |
| VM process physical MiB | 668.9 | 632.8 |

The 36.1 MiB difference is specific to these two diagnostic boots.
The published guest in the table above showed a much smaller difference.

## Previous default host, 2026-12-14

| Metric | Baseline mean at 75863d7 | Previous run | Current run | Reduction from baseline | 80% target |
| --- | ---: | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,074 | 1,059 | 19.7% | 263.7 |
| CPU, % of one core | 8.7595 | 7.146 | 4.201 | 52.0% | 1.7519 |
| Allocated disk, MiB | 439.14 | 305.84 | 305.68 | 30.4% | 87.83 |

The signed host built from `fc31dfc` with the CA rotation fix had SHA-256
`f5d61e35c414e421ba67942e4bf93c016f7860b72850a23b394d4ffedffb458b`.
We ran `vk8s create one` with a fresh home and isolated service ports.
The host downloaded the published guest and OpenSSL. The node, CoreDNS,
Flannel and kube-proxy were ready in 51 seconds. We allowed two minutes
to settle and sampled the four host processes from 23:00:43 to 23:10:43
EET, before the default 15-minute sleep threshold. An earlier attempt
stopped during warm-up when another VM started. It supplied no samples.

CPU is the change in summed user and system time over 600 seconds.
Memory is summed macOS physical footprint at the end. Disk includes
308,224 KiB in the home and 4,796 KiB for the executable. After sampling,
`/readyz` passed, all three system pods showed zero restarts and the
guest command line included `GOMAXPROCS=1`.

This single run includes the Go scheduling and per-vCPU pause changes
together. It cannot isolate either effect. The small memory difference
from the previous run falls within earlier run-to-run variation.
The published assets alone occupied 202,244 KiB, more than twice the
entire disk target. The following guest changes await release.

## Sparse data disks for future guests

### Returning journal blocks to the host

The VM's ten-minute background trim now asks ext4 to checkpoint and
discard the journal after FITRIM succeeds. FITRIM skips journal blocks
because ext4 reserves them even after the corresponding transactions
have reached the filesystem. The guest uses the Linux
[checkpoint ioctl](https://github.com/torvalds/linux/blob/v6.18/fs/ext4/ioctl.c#L1063-L1106).
The [journal driver](https://github.com/torvalds/linux/blob/v6.18/fs/jbd2/journal.c#L2399-L2465)
flushes outstanding transactions and marks the journal empty before
issuing discards. Later writes reuse the same journal. PID 1 logs the
checkpoint result separately in `share/logs/fstrim.log`. If the operation
is unsupported, the ordinary trim still stands. The background task
never issues raw discards or writes zeroes to the journal.

On macOS ARM64, `tests/journal_trim.sh VK8S UNPACKED_ASSETS` booted a
256 MiB test VM with one vCPU, the Alpine kernel and the guest trim
code in a small initramfs harness. After 256 individually synced files,
their checksums and a BusyBox trim, the scratch disk occupied 9,980 KiB
on APFS. The guest's FITRIM reported zero additional bytes. After the
checkpoint the disk occupied 1,760 KiB, a reduction of 8,220 KiB.
A repeat with the fallback checks enabled went from 9,972 to 1,696 KiB.
In both runs all checksums matched before shutdown and after a second
boot. A write after the checkpoint also survived. All four offline
`e2fsck -fn` checks passed. Run `bend tests/journal_trim.bend` without
a VM to check the error reports. The guest test covers a clean
restart and a synthetic write burst.
It does not measure a cluster, crash recovery or the time that writers
may wait while the kernel locks journal updates.

### Journal size and initialization

`scripts/guest/data-template.sh` now creates a 32 MiB ext4 journal.
With e2fsprogs 1.47.4 on macOS ARM64, this reduces the journal from
32,768 to 8,192 blocks of 4 KiB each. Both templates with bounded
growth metadata occupied 656 KiB on APFS before cloning. A journal
that fills over time can account for up to 96 MiB less data per disk.
The change leaves existing disks alone.

When the formatter accepts `assume_storage_prezeroed=1`, the builder
uses it only for a newly created sparse file in a private directory.
The unwritten regions already read as zero. All 128 inode tables
were marked initialized, up from zero on this Mac. This lets the
guest skip background initialization of 256 MiB of inode tables.
Some formatters already mark tables zeroed after discard. Older tools
that reject the option retain lazy initialization.

`tests/data_template.sh` checks the journal size, the unused bytes of
each initialized inode table, the fallback to an older formatter and
refusal to replace an existing disk. Both formats passed `e2fsck -fn`.
In a separate offline test we wrote a file with debugfs, grew a copy
to 64 GiB with resize2fs, reran e2fsck and read back the file intact.

We booted two disposable ARM64 VMs in sequence with the locally built
guest at `e6a9df9`, first with the new template and then with the
previous bounded template. A BusyBox pod mounted a test directory on
the data disk. It wrote four batches of 512 small files using
`dd conv=fsync` for every file and `sync` after each batch.

| Template | Batch 1 | Batch 2 | Batch 3 | Batch 4 |
| --- | ---: | ---: | ---: | ---: |
| 32 MiB journal, tables marked initialized | 4.262 s | 4.241 s | 4.621 s | 4.117 s |
| 128 MiB journal, lazy initialization | 4.314 s | 4.620 s | 4.885 s | 4.301 s |

The smaller journal's start offset went from block 6,206 to 2,386
as its sequence advanced from 650 to 1,157. Each cluster then ran
`create one --upgrade` at the same version. Both VMM PIDs changed.
Both clusters retained a ConfigMap UID, passed API readiness and DNS,
and read back all 2,048 SHA-256 checksums correctly from a new pod.
One run per template cannot establish throughput under sustained load.
A smaller journal may require more frequent checkpoints. These tests
do not measure production footprint or recovery from a power loss.

## Single-node bridge in the next guest build

The host advertises support for starting Flannel on the first
`vk8s node add` when it owns the pinned standalone SQLite configuration
and there are no workers. The published v1.36.6-0c159773 guest predates
this protocol and continues to start Flannel. No user flag is required.

The guest waits up to 30 seconds for the kubelet to register and for
the controller manager to assign a PodCIDR. It then lists all nodes
again and checks for exactly its own node with PodCIDR
`10.244.0.0/24`, the installed CNI tools and an empty CNI configuration
directory. A different allocation, an active Flannel DaemonSet, or a
restore uses the normal networking path. With a matching allocation,
the guest installs a bridge, host-local IP allocation and port mapping
on the control-plane VM. Only external traffic leaving eth0 gets the
extra masquerade rule. CoreDNS, kube-proxy and kube-router stay active.
On ARM64 the new combined guest can [run kube-proxy from the node disk](kube-multicall.md#shared-kube-proxy-on-arm64)
using the imported sandbox image. It restores the upstream proxy image
before activating Flannel for the first worker.

The guest applies the Flannel objects with a selector that cannot
match the required Linux affinity. This avoids starting the DaemonSet
pods and pulling their images on a fresh machine. PID 1 publishes
`share/local-pods-v1` before kubeconfig. On expansion the host asks
PID 1 to reapply the original manifest and waits for rollout and
`/run/flannel/subnet.env` before launching a worker. Failed activation
leaves the marker so a retry repeats the handshake. The control-plane
bridge keeps handling existing and new sandboxes until reboot.
Workers use the standard Flannel CNI plugin.

The offline checks are `bend tests/local_network.bend` and
`python3 tests/local_network.py`. A separate loopback Kubernetes
v1.36.6 API server accepted the deferred manifest and removed the
selector on reapply. This check simulated networking and had no
kubelet. It cannot establish guest reachability or footprint savings.

### ARM64 VM compatibility checks, 2026-12-14

We used an isolated home, separate service ports and locally built guest
assets for each run. The first boot at `6435437` started stock Flannel and
pulled the stock proxy. The guest made its topology decision while the
node was starting. The kubelet logged the PodCIDR about 2.6 seconds
after registration. Waiting for both conditions fixed the fallback in
two subsequent fresh boots.

On each of those boots, the proxy DaemonSet used the preloaded
`registry.k8s.io/pause:3.10.2` image and the guest executable. There
was no Flannel pod. CoreDNS became ready and a BusyBox pod resolved
`kubernetes.default.svc.cluster.local` and retrieved `/version` via
the Service. On the second boot, `tests/netpol_e2e.sh` reported 26
passes with both endpoints on the same node. We sent the guest its
`local-pods-expand-v1` request directly. The stock proxy and Flannel
became ready and an existing pod retained its UID and IP and reached
the API Service by DNS again. No worker was started in that run.

With the guest at `fc31dfc`, two fresh clusters passed
`tests/local_network_e2e.sh` with a real `vk8s node add one`. The first
worker recovered from a TLS timeout pulling kube-proxy. Both nodes ran
the upstream proxy and Flannel. An existing pod kept its UID and IP,
traffic crossed nodes in both directions, and the worker reached a
replacement pod on the original node.

The first cross-node NetworkPolicy test passed the traffic checks but
reported a rule-order failure. The captured rules showed kube-router
first. A large synthetic table reproduced exit 141 when the reader
closed its pipe early. After making the reader consume the entire
table, all 28 checks passed on the second cluster, including deny and
selective allow through the Service and directly by pod IP.

On a fresh single-node VM, `tests/local_network_restart.sh` checked
the initial boot, a same-version `create --upgrade` with a different
VMM PID, `certs rotate` and `certs rotate-ca`. Each stage preserved a
ConfigMap UID and the shared proxy, ran no Flannel pod, passed
`/readyz` and let a new pod resolve DNS and reach the API Service.
Only the last stage changed the CA.

The first CA rotation attempt exposed a circular dependency. The host
checked `/livez` with its old CA before asking the guest to publish the
new one. The guest now publishes immediately after replacing the PKI,
and the host imports the sanitized credentials before checking liveness.
The successful test used both changes. The published v1.36.6-0c159773
guest lacks the early publication step. These local runs establish
compatibility for the tested operations only.

### VM snapshot restore on ARM64, 2026-12-15

The host marks VM snapshots when the cluster uses the generated
single-server settings and has no user values file. On restore it
regenerates those settings only for a matching v1.36.6 SQLite snapshot
without workers on the pinned guest. Older snapshots have no marker
and keep the previous restore behavior.

A guarded restore stopped when the CLI reached about 1.7 GiB RSS.
The tar decoder multiplied an octal accumulator by eight through one
recursive call per unit. A Unix timestamp alone caused hundreds of
millions of calls. On the same archive with the same short gzip reads,
switching to native natural-number multiplication reduced peak RSS
of the standalone format check from 1,721 MiB to 7 MiB. The probe also
limits decompression per call and checks the first 4 KiB before
falling back to the original 1 MiB prefix for long headers.

With a locally built ARM64 guest, a fresh cluster completed snapshot,
delete and restore. The restore command peaked at 16.7 MiB RSS, excluding
the VM and services. The ConfigMap UID and generated settings matched
the originals. CoreDNS and the shared proxy were ready, the API passed
readiness and Flannel remained deferred. This compatibility test does
not measure production idle footprint.

For release validation, use a fresh disposable default cluster with
the new guest. Run `tests/local_network_e2e.sh /path/to/vk8s NAME`
to check DNS, Service access, pod identity and connectivity across
worker addition. It leaves the worker for `tests/netpol_e2e.sh`.
Run `tests/local_network_restart.sh /path/to/vk8s NAME` on a separate
fresh ARM64 cluster. Verify snapshot restore and a version change too.
Measure production defaults in a separate fresh cluster before adding
workloads or workers.

## Go scheduling on the default single node

On cold boot the host now adds `GOMAXPROCS=1` for the generated
standalone SQLite configuration with the default v1.36.6 assets,
no workers, two vCPUs and 2,048 MiB of RAM. Both vCPUs remain available
to run separate processes. Go processes that inherit the setting can
execute Go code on one CPU at a time, which may reduce peak throughput.
Explicit guest assignments take precedence. Set `VK8S_GOMAXPROCS=0`
on the host to leave Go scheduling to the runtime. Resuming a snapshot
keeps the existing environment.

An [earlier scheduling trial](footprint-2026-12-11.md#matched-baseline-and-guest-go-scheduling)
on a development guest saw 19.7% lower idle CPU and 23 MiB higher physical
memory in one comparison. The production measurements below predate
this change. The latest run at the top includes it.

## Single API server on Kubernetes v1.36.6

The signed host built on e7e779c with the change below had SHA-256
`f9169175e6261c534d4a18fe22c37ddded62834e3f1f8fcbc01ab550de11cb32`.
Plain `vk8s create one` in a fresh home with isolated service ports
downloaded the published v1.36.6-0c159773 guest and OpenSSL. The node
and three system pods were ready after 53 seconds. We let them settle
for two minutes, then measured ten awake minutes with automatic sleep
enabled. Allocated space covers 308,384 KiB in the home and 4,796 KiB
for the executable.

| Metric | Baseline mean at 75863d7 | Previous host | This run | Reduction from baseline | 80% target |
| --- | ---: | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,097 | 1,074 | 18.5% | 263.7 |
| CPU, % of one core | 8.7595 | 7.528 | 7.146 | 18.4% | 1.7519 |
| Allocated disk, MiB | 439.14 | 306.12 | 305.84 | 30.4% | 87.83 |

An earlier build with the same fresh-cluster settings also applied
them to old clusters. It used 1,113 MiB and 7.083% of one core.
Both CPU samples were lower than on the previous host. Memory varied
in both directions. These runs give little evidence of a change in
disk use or memory from skipping the renewals.

The single API server has no peers. New standalone SQLite VMs with
no initial workers or values on the pinned v1.36.6 guest now disable
`UnknownVersionInteroperabilityProxy` and `APIServerIdentity` together.
The [proxy depends on identity](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/features/kube_features.go#L2824).
Tools that discover API servers from Leases in kube-system will no
longer find one by default. Existing clusters keep their settings
because the [identity gate also controls garbage collection](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/controlplane/apiserver/server.go#L257-L292)
of old identity Leases. When the asset version or topology no longer
qualifies, a cold boot drops the two flags only from an exact match
for the generated file with no caller values.

The node Lease advanced during the sample. We counted 72 Lease updates
since startup, zero peer operations and no API server identity Lease.
Hibernation and resume preserved pod UIDs and restart counts. Pod IPv4,
DNS, snapshot usage, watch events and a 300-ConfigMap workload passed.
A same-version `create one --upgrade` preserved a ConfigMap UID and
value and the generated configuration. The version-switch check used
the Bend tests. We did not boot a second Kubernetes version here.

### Idle requests over three minutes

We ran a separate diagnostic on each signed host above, using the
same guest and plain create. After the two-minute settle, we started
a sleeping hostPID pod from the cached flannel image to read process
CPU counters. We waited 20 seconds, then sampled the API server's
`/metrics`, guest process counters and kubelet metrics twice with
180 seconds between samples. These runs include an observer pod and
are excluded from the footprint table.

| Counter increase | Previous host | New host |
| --- | ---: | ---: |
| Storage requests, all operations | 223 | 144 |
| Peer IP record reads / updates | 18 / 18 | 0 / 0 |
| Lease reads / updates | 35 / 35 | 17 / 17 |
| Storage events received | 53 | 17 |
| Watch events sent | 53 | 17 |

The request counts use `etcd_request_duration_seconds_count` on
the default SQLite-backed Kine endpoint. Peer and Lease operations
account for 72 of the 79 fewer requests. All watch events in both
samples were Leases. Kine CPU fell from 1.61 to 1.43 seconds and
API server CPU from 1.33 to 1.24 seconds. PID 1 also varied from
2.64 to 2.05 seconds, so the change in overall CPU cannot be
attributed entirely to these requests.

### Executable residency at 871f6da

We started another default cluster on the same host and guest, waited
two minutes after rollout and added a sleeping hostPID observer with
SYS_PTRACE to read process memory statistics. We sampled 20 seconds
later and again after 180 seconds. This diagnostic is outside the
production table. The observer itself starts a sandbox, runs runc
and invokes CNI.

On the guest, a helper mapped the root-owned executable files with
PROT_NONE and counted resident pages with mincore. We counted each
named binary once, including when both /proc/PID/exe and the guest
binary directory referred to it. We summed Pss from /proc/PID/smaps
for mappings of the same executable across processes. Overlay
mounts can report different device numbers for the same file, so
we matched the unique executable names below. Values are KiB.

| Executables | Resident at start | Mapped PSS at start | Resident at end | Mapped PSS at end |
| --- | ---: | ---: | ---: | ---: |
| API server | 61,380 | 42,596 | 62,404 | 43,808 |
| Controller manager and scheduler | 76,820 | 47,760 | 77,588 | 48,988 |
| Kubelet | 44,488 | 40,288 | 44,680 | 40,576 |
| Flannel daemon, kube-proxy and CoreDNS | 111,748 | 53,644 | 111,872 | 54,412 |
| Kine, containerd and kube-router | 96,492 | 70,412 | 96,492 | 70,832 |
| runc | 11,232 | 0 | 11,232 | 0 |
| Five CNI executables in /opt/cni/bin | 21,472 | 0 | 21,472 | 0 |

The guest reported 480,500 KiB cached and 353,612 KiB anonymous
at the end. Even the anonymous total alone exceeds the 263.7 MiB
host target. The two columns measure overlapping memory. Their
difference is only a guide to what to investigate. Mappings can
include private dirty pages, tmpfs retains files without mappings,
and discarding a page may trigger a later fault. In particular,
the 21,472 KiB of CNI files are copies in the guest root tmpfs.
The [shared CNI build](kube-multicall.md#sharing-the-cni-plugins)
reduces those copies in future guests.

For a separate view of anonymous memory, we summed Pss for mappings
with device 00:00 and inode 0, grouped by the process name. This
includes stacks and excludes private pages in file mappings. The two
samples gave 159,664 and 159,732 KiB for the API server. The controller
manager and scheduler together used 54,060 and 53,808 KiB. Across all
processes we measured 348,036 and 345,868 KiB. Even eliminating the
entire controller and scheduler share would leave about 285 MiB in
these mappings alone. The API server accounts for 46% of this total
and warrants a live heap profile before changing process boundaries.

## vCPU exits and pause accounting

The signed macOS ARM64 host built from c8a0b0b with the
[pause counter change](#pause-counter) had SHA-256
`93866febef0ee1248d5b90867e9d42bb4932365ec97e65206dc9be115706f8ff`.
With only the home and service ports isolated, plain `vk8s create one`
downloaded v1.36.6-0c159773 and OpenSSL. The node and three system pods
were ready after 52 seconds. We allowed two minutes to settle and measured
ten awake minutes with automatic sleep enabled.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,097 | 16.8% | 263.7 |
| CPU, % of one core | 8.7595 | 7.528 | 14.1% | 1.7519 |
| Allocated disk, MiB | 439.14 | 306.12 | 30.3% | 87.83 |

The home occupied 308,672 KiB and the executable 4,796 KiB. Compared
with [the previous host](#small-file-reads-during-layer-creation), memory
fell 14 MiB and CPU rose 0.038 percentage points. One pair of runs
does not establish a change in idle CPU or memory.

The VMM used 45.14 CPU seconds. The two vCPU threads accounted for
about 42.93 seconds including guest execution. The main thread used
2.21 seconds. The VMM control socket's `status json` reported 71,869
MMIO exits before the sample and 103,187 afterwards. HVC and system
register counts stayed constant. At about 52 exits per second the
pause counter accounts for little of the idle workload.

After sampling, `vk8s pause one` hibernated the VM in 1.84 seconds.
`vk8s resume one` took 0.13 seconds. The node was Ready, the API
answered `/readyz` and all system pod UIDs and restart counts matched.
Pod IPv4 and DNS, shared snapshot Usage, watches and 300 ConfigMap
creates passed after resume. Cleanup left no test processes.

## Where the VM spent CPU time

A separate diagnostic boot of the c8a0b0b host used the published
v1.36.6-0c159773 guest with plain `vk8s create one`. Two minutes after
CoreDNS rollout we collected macOS `ps -M` and Linux `/proc/stat` twice,
180 seconds apart. The guest counters came from an exec in the existing
Flannel pod. This short interval includes probe overhead.

* The VMM used 13.37 CPU seconds. Its two vCPU threads used about
  12.62 seconds and the main thread used about 0.76 seconds. Thread
  times round individually. The vCPU times include hypervisor work.
* Linux accounted for 4.81 seconds of user work, 2.90 seconds of
  system work and 1.06 seconds of softirq work. The Linux and macOS
  counters overlap and use different clocks.
* The guest saw 290,561 context switches and 182,134 interrupts,
  including 110,856 on IRQ 11 and 63,860 on IRQ 2. These correspond
  to the virtual timer and call-function IPI on this ARM64 guest.

### Go CPU query experiment

An experimental host passed `GODEBUG=updatemaxprocs=0` to skip
[automatic Go CPU limit updates](https://pkg.go.dev/runtime#GOMAXPROCS).
The kernel command line contained the setting and a fresh pod did
not inherit it. The probe lacked permission to read the service
environments, so we could not confirm inheritance by individual daemons.
Over ten awake minutes after the usual two-minute settle the cluster
used 7.571% of one core, 1,093 MiB physical memory and 305.73 MiB
allocated disk. The previous host used 7.490% CPU. We dropped the
experiment because this run gave no evidence of an idle CPU saving.

### Pause counter

The host backports bend-vmm ffa28dd to the pinned effect. A vCPU
still enters under the pause mutex. When it leaves, an atomic decrement
publishes completion. `Hvf.pause_state` polls this count. The condition
variable serves pause and snapshot events, which retain their wakeups.
The updated `tests/vcpu_wait.py` holds the mutex while the worker exits
and checks that the count reaches zero before releasing it.

A macOS ARM64 microbenchmark compiled the old and new gate functions
with Clang `-Oz`, alternating order over 13 pairs. Each thread entered
and left the gate 500,000 times. With one thread median process CPU
fell from 5.29 to 3.28 ms and with two threads from 88.57 to 27.61 ms.
These loops deliberately maximize contention and execute no guest code.

### Per-vCPU pause gate

The default host build backports bend-vmm e7e23dc. Each vCPU now
marks itself active with a compare-and-exchange and clears that bit
on exit. A pause or snapshot sets a separate bit on every vCPU,
including idle CPUs. A racing entry either succeeds before that
mark and counts as active, or takes the mutex and checks for work.
Exit preserves the mark. On the next entry the owner services any
pending snapshot, waits for resume if necessary and applies the
accumulated timer offset. Routine entries no longer take the shared
mutex or update a shared count.

The tradeoff is that pause and snapshot requests mark all 64 slots.
Status reads scan them to count active vCPUs. During a pause the
count can only fall. While running it is a sample across slots.

We compiled the previous and current pinned gate functions with
Clang `-Oz` on macOS ARM64. Each thread ran 500,000 entry and exit
pairs on its own simulated CPU. The table shows median process CPU
time over 13 pairs, alternating order.

| Threads | Previous, ms | Per-vCPU, ms |
| --- | ---: | ---: |
| 1 | 2.752 | 2.157 |
| 2 | 25.804 | 4.249 |

These tight loops emphasize contention. They exclude the hypervisor,
guest execution and pause requests. They cannot establish a change
in production idle CPU. A separate prototype with one shared atomic
word took 53.3 ms with two threads and was discarded.

`tests/vcpu_wait.py` races two simulated vCPUs against 500 pauses,
checks that both can enter while the control mutex is held and
exercises missed notifications, snapshots and timer correction.
The pinned effect and upstream harness passed under ThreadSanitizer
and under AddressSanitizer with UndefinedBehaviorSanitizer.
Live hibernation and resume remain unverified for this change.

## Small file reads during layer creation

The signed macOS ARM64 host built from c79c9ab with
[combined reads](layers-compress.md#reading-small-files-and-the-next-header-together-2026-12-14)
had SHA-256 `0fe34ec35f90423e023070684296b5361d0a6c6b6a433ab13e82a0e68814a064`.
With only the home and service ports isolated, plain `vk8s create one`
used the pinned VMM and downloaded v1.36.6-0c159773 and OpenSSL.
The node and three system pods were ready after 53 seconds. We allowed
two minutes to settle and measured ten awake minutes with automatic
sleep enabled.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,111 | 15.7% | 263.7 |
| CPU, % of one core | 8.7595 | 7.490 | 14.5% | 1.7519 |
| Allocated disk, MiB | 439.14 | 306.05 | 30.3% | 87.83 |

The home occupied 308,600 KiB and the executable 4,796 KiB, up 16 KiB
for the executable. The layer directory stayed at 81,628 KiB. At the
start of the sample the layer service had spent 1.68 CPU seconds versus
1.78 in the previous run. Its reported CPU time stayed constant during
both ten-minute windows. The VMM used 44.91 of the 44.94 CPU seconds
in this window and accounted for 1,077 MiB. Whole-cluster CPU rose
0.330 percentage points and memory fell 7 MiB. These two runs cannot
establish an effect on idle resource use.

Pod IPv4 and DNS, shared snapshot Usage, watches and 300 ConfigMap
creates passed after the sample. Cleanup left no test processes.

## Guest RAM remap retries

The signed host based on da09a5e with [bend-vmm a187f31](#tracking-host-writes-to-guest-memory)
backported to the pinned VMM had SHA-256
`854ce4ef563022d5d3a1128ed2f99969d0012f2b8d88cd0b69b95127dd7db4b1`.
With only the home and ports isolated, plain `vk8s create one` downloaded
v1.36.6-0c159773 and OpenSSL. The node and three system pods were ready
after 54 seconds. After two minutes to settle, we measured ten awake
minutes with automatic sleep enabled.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,118 | 15.2% | 263.7 |
| CPU, % of one core | 8.7595 | 7.160 | 18.3% | 1.7519 |
| Allocated disk, MiB | 439.14 | 306.43 | 30.2% | 87.83 |

The VMM accounted for 1,083 MiB. The home occupied 309,004 KiB
and the executable 4,780 KiB. Compared with the run below, memory
rose 13 MiB and CPU fell 0.123 percentage points. A single pair
cannot attribute either difference to the new scan. Pod IPv4 and
DNS, snapshot usage, watches and 300 ConfigMap creates passed after
the sample. Cleanup left no test processes.

## Layer metadata assembly

The signed host based on 2192504 with the [metadata assembly change](layers-compress.md#assembling-metadata-once-2026-12-14)
had SHA-256 `4013eb0cb534839fbc9a361370e8cffb6ee6ffb7e24173a83df4219895e35409`.
With only home and ports isolated, plain `vk8s create one` used the
pinned VMM and downloaded v1.36.6-0c159773 and OpenSSL. The node and
three system pods were ready after 53 seconds. We allowed two minutes
to settle and sampled ten awake minutes with default sleep enabled.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,105 | 16.2% | 263.7 |
| CPU, % of one core | 8.7595 | 7.283 | 16.9% | 1.7519 |
| Allocated disk, MiB | 439.14 | 306.62 | 30.2% | 87.83 |

Compared with the preceding run, the layer service went from 20 to
19 MiB and the VMM from 1,041 to 1,071 MiB. The total rose 28 MiB
after rounding. The layer store stayed at 81,628 KiB. The home
occupied 309,196 KiB and the host executable 4,780 KiB. The reduction
in peak writer memory during offline tests did not translate into a
measurable improvement in whole-cluster idle memory in this comparison.
Pod IPv4 and DNS, snapshot usage, watches and the 300-ConfigMap workload
passed after sampling. Cleanup left no test processes.

## Reusing files across releases

The signed host based on 5087324 with the installer changes had SHA-256
`cce9d38b03f6dc60710bf2092d08c1ea34c2119b25460ae2f9cc957b88bec94e`.
With only home and ports isolated, `vk8s create one` used the pinned
VMM, published v1.36.6-0c159773 guest and OpenSSL. The node and three
system pods were ready after 53 seconds. We allowed two minutes to
settle and sampled ten awake minutes with default sleep enabled.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,077 | 18.3% | 263.7 |
| CPU, % of one core | 8.7595 | 7.286 | 16.8% | 1.7519 |
| Allocated disk, MiB | 439.14 | 306.00 | 30.3% | 87.83 |

The fresh home used 308,560 KiB and the executable used 4,780 KiB.
There was no previous installation to reuse. The post-sample watch
and 300-ConfigMap checks passed.

Separately, the published ARM64 guest and the [staged candidate](kube-multicall.md#arm64-release-candidate-at-7012966)
have identical kernel and OpenSSL files. Together they account for
16,000,800 unpacked bytes and 12,944,976 bytes of candidate downloads
that a cache hit can skip. The root and role disks changed. These
are file lengths. APFS can charge the same shared blocks to both
files in `du`, so physical savings cannot be inferred from those lengths.

We also tested the generated installer with downloads disabled and the
freshly installed files exposed under a different release name. The
kernel, both libraries and two role disks all had distinct inodes and
matching APFS clone IDs between source and destination. Both library
signatures verified. This check deliberately used identical role disks
to exercise reuse. Linux reflinks remain untested on a native filesystem.

## Larger Zstd blocks for large layers

A fresh default installation on macOS ARM64 used the signed host based
on 4de6e46 with SHA-256
`f7cc063c3e187efa55580ffc7216124350147e8d6e6a7381f95f8b83dd0a2786`.
Only the home and service ports were isolated. Plain `vk8s create one`
used the pinned VMM and downloaded v1.36.6-0c159773 and OpenSSL.
The node and three system pods were ready after 54 seconds. We waited
two minutes and sampled ten awake minutes with default sleep enabled.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,077 | 18.3% | 263.7 |
| CPU, % of one core | 8.7595 | 7.275 | 16.9% | 1.7519 |
| Allocated disk, MiB | 439.14 | 305.73 | 30.4% | 87.83 |

The layer store used 81,628 KiB, down 2,052 KiB from the run below.
The [new writer](layers-compress.md) produced five 512 KiB block
images and 23 with 128 KiB blocks. All 28 used Zstd. The home occupied
308,304 KiB and the executable 4,764 KiB. Existing stores keep their
old images until normal garbage collection.

The VM accounted for 1,042 MiB and 43.62 of 43.65 CPU seconds.
The layer service used 20 MiB and stayed at 1.72 CPU seconds. Guest
counters showed 499,676 KiB cached, 47,444 KiB buffers and 345,196 KiB
anonymous pages. One sample per build cannot establish a change in
idle CPU or memory. Readiness, pod IPv4 and DNS, shared snapshot
usage, watch replay and the 300-ConfigMap workload passed. Cleanup
left no test processes.

## Read-ahead on fresh installs

On macOS ARM64, plain `vk8s create one` downloaded the pinned
v1.36.6-0c159773 release and OpenSSL. The signed host based on a83c64b
had SHA-256 `a6fa5768d23b0542ef52a3ae5ce1c2953da3ddd3f0bb0226d0bcd31618a81585`.
Only the home and service ports were isolated. The installer applied the
[boot script backport](../RELEASE.md#one-release-per-asset-arch).
This run used the published VMM and separate Kubernetes executables.
The node and three system pods were ready after 53 seconds including
downloads. We waited two minutes and measured ten awake minutes with
default idle sleep.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,086 | 17.6% | 263.7 |
| CPU, % of one core | 8.7595 | 7.258 | 17.1% | 1.7519 |
| Allocated disk, MiB | 439.14 | 307.87 | 29.9% | 87.83 |

The VM used 1,050 MiB and 43.51 of 43.55 CPU seconds. The home
occupied 310,496 KiB and the executable 4,764 KiB. Compared with the
previous run below, physical memory fell 142 MiB. Guest Cached fell
from 615,904 to 503,104 KiB and Buffers from 74,684 to 49,284 KiB.
Anonymous pages rose from 340,496 to 345,176 KiB. The savings came
primarily from loading fewer disk pages. The small differences in CPU
and disk use are inconclusive with one run per build.

After sampling, sysfs showed 256 KiB read-ahead on vda, vdc, vdd and
vde and 8,192 KiB on writable vdb. The node passed readiness, new pod
IPv4 and DNS, snapshot usage, watches and a 300-ConfigMap workload.
The cluster and image cache stopped cleanly. The AMD64 archive passed
an offline installation and byte comparison only.

## Default cluster with compact tar header reads

One fresh macOS ARM64 run used the default signed host from 98f4e14
with [compact header reads](layers-compress.md). Its SHA-256 was
`d1e2e97a772b06aad6394abfff84b95053a4af2a51bea7feb6c73b645c9ab1af`.
The host used the published VMM pin. Only the home and service ports
were isolated. Bare `vk8s create one` downloaded the pinned
v1.36.6-0c159773 assets and OpenSSL. This excludes all local guest
rebuilds. The node and three system pods were Ready after 53 seconds
including downloads. We waited two minutes and measured ten awake
minutes with normal idle sleep enabled.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,228 | 6.9% | 263.7 |
| CPU, % of one core | 8.7595 | 7.286 | 16.8% | 1.7519 |
| Allocated disk, MiB | 439.14 | 308.03 | 29.9% | 87.83 |

The VM accounted for 1,193 MiB and 43.69 of 43.72 CPU seconds.
The layer service used 20 MiB and stayed at 1.76 CPU seconds over
the sample. The guest reported 615,904 KiB cached, 74,684 KiB of
buffers and 340,496 KiB of anonymous memory. The isolated home
occupied 310,656 KiB including 202,244 KiB of assets, 83,680 KiB
of layers and 24,460 KiB of cluster state. The signed executable
occupied 4,764 KiB. All 28 SquashFS images matched the SHA-256
of the earlier Zstd 4 control files.

Readiness, pod lists, new pod IPv4 and DNS, shared snapshot Usage,
watch replay and the 300-ConfigMap workload passed. All system pods
had zero restarts. Cleanup left no test processes. Relative to the
previous sample the changes are small and mixed. This run establishes
no idle improvement from the new layer reader. Its measured benefit
is in building images on a cold pull.

## Default cluster with exact SquashFS paths

One fresh macOS ARM64 run used the default signed host built from
8d4aaab with the [layer writer change](layers-compress.md). Its
SHA-256 was `c2726447140d2a50794a8ff53d8e5a143c983cee8dbc1d4a1dd016c90afadf94`.
The build used the published VMM pin. Only the home and service
ports were isolated. Bare `vk8s create one` downloaded the pinned
v1.36.6-0c159773 assets and OpenSSL. The node and three system pods
were Ready in 54 seconds including downloads. This run excludes the
unpublished multicall and SQLite-only Kine disks.

| Metric | Baseline mean at 75863d7 | This run | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,227 | 6.9% | 263.7 |
| CPU, % of one core | 8.7595 | 7.151 | 18.4% | 1.7519 |
| Allocated disk, MiB | 439.14 | 308.34 | 29.8% | 87.83 |

After two minutes of settling, the four processes spent 42.91 CPU
seconds over 600 awake seconds. The VM used 42.88 seconds and
1,192 MiB. The layer service used 20 MiB and its CPU time stayed at
1.90 seconds throughout the interval. Its time at the start of the
window was 1.94 seconds at d10cfd2. These single observations cannot
establish a change in startup or idle CPU. The standalone writer
comparison isolates the cost of constructing the images.

The 310,976 KiB home included 202,244 KiB of assets, 83,680 KiB of
layers and 24,780 KiB of cluster state. The signed executable used
4,764 KiB. All 28 SquashFS files matched the SHA-256 of their
counterparts in the earlier Zstd 4 control store. Guest counters
showed 615,080 KiB cached, 74,700 KiB buffers and 341,228 KiB
anonymous pages.

Readiness, 30 pod lists, new pod IPv4 and DNS, shared snapshot Usage,
watch replay and the 300-ConfigMap workload passed. Ordinary list
medians were 12.33 and 20.37 ms. The system pods had zero restarts
after the idle window. Cleanup left no test processes.

## Default cluster at d10cfd2

One fresh `vk8s create one` downloaded the pinned v1.36.6-0c159773
guest and OpenSSL archives. The signed executable had SHA-256
`21b4844034d25b56af2030f7d42605931a048c3d24c346de8caed3ae5a772238`.
Only the home and service ports were isolated. The node and three
system pods were Ready after 57 seconds, including downloads. After
two minutes of settling we measured all four processes for ten awake
minutes. This single observation needs replication.

| Metric | Baseline mean at 75863d7 | d10cfd2 | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Physical memory, MiB | 1,318.5 | 1,229 | 6.8% | 263.7 |
| CPU, % of one core | 8.7595 | 7.246 | 17.3% | 1.7519 |
| Allocated disk, MiB | 439.14 | 307.95 | 29.9% | 87.83 |

| Process | Physical MiB, rounded | CPU seconds over 600 s |
| --- | ---: | ---: |
| VM | 1,194 | 43.45 |
| Layer service | 20 | 0.00 |
| Cache | 12 | 0.03 |
| Idle proxy | 3 | 0.00 |

Process times have 0.01 s resolution. The CPU percentage above uses
the benchmark's usual three-place truncation. The isolated home
used 310,572 KiB including 202,244 KiB of assets, 83,680 KiB of layers
and 24,376 KiB of cluster state. The executable added 4,764 KiB.
All three expected files had the macOS compressed flag. The guest
reported 615,644 KiB cached, 76,180 KiB buffers and 345,304 KiB
anonymous pages. These are guest counters within the VM footprint.

Readiness, 30 pod lists, new pod IPv4 and DNS, shared snapshot Usage,
watch replay and the 300-ConfigMap workload passed. Ordinary list
medians were 13.80 and 15.87 ms. Cleanup left no test processes.
The [new multicall guest build](kube-multicall.md) is separate from this run.

## Paired measurements at 82c372d

Two fresh `vk8s create one` runs used the macOS ARM64 host with a
packed static table and the same downloaded guest and VMM pin as
031af44. No flags, settings file or resource overrides were needed.
Each VM had two vCPUs, 2,048 MiB, SQLite and a 900-second sleep timeout.
We measured all four vk8s processes over ten awake minutes after the
two-minute settle. The baseline uses the two original release runs
representing main at 75863d7.

| Metric | Baseline at 75863d7 | Measured at 82c372d | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Host physical memory, MiB | 1,318.5 | 1,233 | 6.5% | 263.7 |
| CPU, % of one core | 8.7595 | 7.278 | 16.9% | 1.7519 |
| Allocated disk, MiB | 439.14 | 312.09 | 28.9% | 87.83 |

| Run | Physical MiB | CPU, % of one core | Allocated KiB | Cluster state KiB | Cold start, s |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 | 1,243 | 7.336 | 319,780 | 24,976 | 50 |
| 2 | 1,223 | 7.220 | 319,376 | 24,572 | 52 |

Both runs passed readiness, 30 pod lists, new pod IPv4 and DNS, shared
snapshot Usage and the ConfigMap watch replay described below. Each
server reported zero watch cache initializations. The two batches of
ordinary 300-object LISTs had median latencies of 14.01 and 17.15 ms
in run 1 and 17.61 and 16.44 ms in run 2.

### Packed host executable

The default macOS build stores small integers and common string links
as one-byte codes. Clang evaluates the remaining words in a literal
table. At startup the runtime expands directly into the existing Bend
heap. The full host's 141,709 words took 1,133,672 bytes before packing
and 193,477 bytes after. A verification build compared all decoded words
against the original table with memcmp. The signed executable used
5,420 KiB, down from 6,336 KiB at 031af44. Its SHA-256 was
`da9edcd06bf496998781b1b9c73325102fb24b9ecedff84e7ce6a34b6f5ce616`.

The executable saved 916 KiB. Writable cluster state grew by 414 KiB
on average across the two pairs, leaving a 502 KiB overall saving.
Differences in CPU and memory between these two builds were smaller
than the variation between runs. Across 30 alternating warm executions
per binary, median process CPU for `vk8s version` was 3.144 ms before
packing and 3.142 ms after.

### LAN buffer storage

The VMM formerly stored its empty LAN packet buffers alongside three
file descriptors initialized to −1. Separating the descriptors lets the
loader supply zero-filled storage for the buffers. The layout preserves
the frame size and the eight simultaneous senders. The change landed
in bend-vmm ec27ac4. Until the VMM pin includes it, the macOS host build
recognizes the old declaration in the generated C and separates the same
fields. A VMM with the new layout passes through unchanged.

We reused the C emitted for 82c372d with the published VMM pin. A second
emission with temporary compiler caches cleared periodically produced
the same SHA-256. We compiled the host serially in smaller parts under a
memory guard. The original three-part compilation with the new layout
reached the temporary 2,650 MiB build cap.

| Build | Signed executable KiB | Peak compile RSS KiB from C |
| --- | ---: | ---: |
| 82c372d, three parts, original layout | 5,420 | 3,402,560 (verification build) |
| Separate descriptors, six parts | 5,088 | 2,030,352 |
| Separate descriptors, five parts | 5,036 | 2,312,016 |

The five-part build is now the default. Compared with 82c372d the
Mach-O data section shrank from 595,232 to 1,696 bytes. The text
section grew from 4,014,024 to 4,208,952 bytes. The signed executable
saved 384 KiB overall. Its SHA-256 was
`d1380d88b7fffde02c04e63d07e1f8cd833d6f2d7f4dadced664e7a50d427bdb`.

A fresh bare create downloaded the pinned assets, reached node readiness
and completed CoreDNS rollout. All three system pods showed zero
restarts. The laptop's memory reserve guard stopped the run during
sampling and removed the VM and helpers. An earlier separate trial of
skipping periodic Go CPU quota checks also ended early. Neither run
contributes a whole-cluster footprint figure. We left Go settings
unchanged.

## Previous production defaults at 031af44

Each run used `vk8s create one` without flags, a settings file or resource
overrides. The default VM still has two vCPUs, 2,048 MiB and a 900-second
sleep timeout. We used the published guest, host libraries and pinned VMM
in both builds. The updated build adds a host-generated API server
setting to the control-plane share at creation. It skips the watch cache
for standalone SQLite VMs with zero initial workers and empty values.
Nonempty caller values pass through unchanged. Existing clusters keep
their configuration, including when a worker joins later.

The baseline is the original pair of release runs below, representing
main at 75863d7. The updated column averages two fresh ten-minute awake
samples using the same measurement and isolation procedure.

| Metric | Release | Updated | Reduction | 80% target |
| --- | ---: | ---: | ---: | ---: |
| Host physical memory, MiB | 1,318.5 | 1,237.5 | 6.1% | 263.7 |
| CPU, % of one core | 8.7595 | 7.303 | 16.6% | 1.7519 |
| Allocated disk, MiB | 439.14 | 312.58 | 28.8% | 87.83 |

Compared with the earlier compact build at e2be542, skipping the cache
reduced idle CPU by 18.1% and increased memory by 12 MiB. Disk use
changed by less than 1 MiB. The pinned assets alone occupy 200.6 MiB.
These samples do not establish a market ranking.

### Follow-up runs in order

| Build | Physical MiB | CPU, % of one core | Allocated KiB | Cold start, s | Watch cache initializations |
| --- | ---: | ---: | ---: | ---: | ---: |
| Updated | 1,238 | 7.326 | 320,244 | 52 | 0 |
| Release workload control | 1,344 | 8.730 | 449,792 | 54 | 58 |
| Updated | 1,237 | 7.280 | 319,916 | 50 | 0 |

The updated executable had SHA-256
`ec75b0efbb05a7fa98fea820468055daaa78970802ffdcf1b6f0990976ec6abb`.
All three runs passed readiness, pod listing, pod IPv4 and DNS, and
shared snapshot Usage checks after the idle window. The system pods
had zero restarts. A watch from an earlier resource version replayed
ADDED, MODIFIED and DELETED for the test ConfigMap in order on all three.

We then used two HTTPS clients to create 300 ConfigMaps with 1 KiB
values in a new namespace. Each of two rounds issued 24 LISTs with
resourceVersion=0, 24 ordinary LISTs and 60 single-object GETs. The
middle release run provides the workload control because the original
two release runs ended before this additional test.

| Build | Create 300, s | Ordinary LIST median, ms | LIST with rv=0 median, ms | GET median, ms |
| --- | ---: | ---: | ---: | ---: |
| Updated 1 | 0.841 | 13.93 / 14.05 | 17.89 / 13.81 | 1.05 / 1.26 |
| Release | 4.208 | 7.02 / 7.63 | 9.12 / 7.10 | 0.86 / 0.80 |
| Updated 2 | 0.702 | 16.09 / 15.51 | 18.01 / 15.80 | 0.92 / 1.06 |

Large LISTs cost roughly twice as much time. For list-heavy clusters,
set `--watch-cache=true` in the API server extraArgs in a values file.
The create times varied substantially across builds. One release
workload sample cannot establish a throughput improvement.

### Host peer lease experiment

After 031af44 we tried passing the local guest's single-server setting
`--feature-gates=UnknownVersionInteroperabilityProxy=false` to the
published guest through the same generated configuration. One bare
create with the same procedure used 1,251 MiB, 8.005% of one core and
320,312 KiB of disk. The API server reported zero peer operations among
1,872 storage operations and zero watch cache initializations. Watch
replay, readiness, IPv4, DNS and shared snapshot Usage passed. CPU and
memory both exceeded the two earlier samples. We dropped the host change
and excluded this experimental build from the current defaults above.

### Tick suppression experiment

We built a host that requested `nohz_full=1` on two-vCPU VMs.
The guest kernel command line and /sys/devices/system/cpu/nohz_full
both confirmed CPU 1. One bare create using the same measurement
procedure took 8.990% of a core, 1,228 MiB of physical memory and
320,372 KiB of disk. The system passed the functional checks including
watch replay. A 9.5 MiB decrease from the watch-cache-off pair came
with 1.687 percentage points more CPU. We dropped the change.

## Earlier comparison with the watch cache enabled

We ran `vk8s create one` with no options in four fresh homes on the
same Mac. Each run downloaded its pinned guest assets and OpenSSL,
connected to the new cluster, and left automatic sleep enabled.
The default VM had two vCPUs and 2,048 MiB. All four runs used
SQLite, the shared layer store and the API watch cache. Each API
server reported 58 watch cache initializations. No local guest
build, local VMM checkout, settings file or resource override was used.

### Earlier results

The release is the production baseline for 75863d7. The candidate is
a local build of main with the new default macOS build settings.
Each row averages two ten-minute awake samples.

| Metric | Release | Candidate | Change | 80% reduction target |
| --- | ---: | ---: | ---: | ---: |
| Host physical memory, MiB | 1,318.5 | 1,225.5 | −7.1% | 263.7 |
| CPU, % of one core | 8.7595 | 8.9140 | +1.8% | 1.7519 |
| Allocated disk, MiB | 439.14 | 312.75 | −28.8% | 87.83 |

Both pairs showed higher CPU for the candidate. Two pairs cannot
establish a long-term difference or isolate the effect of compilation.
These results supersede the tuned profiles for tracking the production
target. They provide no comparison with other distributions.

| Order | Build | Physical MiB | CPU, % of one core | Allocated KiB | Cold start, s |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Release | 1,318 | 8.693 | 450,004 | 53 |
| 2 | Candidate | 1,229 | 8.870 | 320,396 | 52 |
| 3 | Candidate | 1,222 | 8.958 | 320,112 | 52 |
| 4 | Release | 1,319 | 8.826 | 449,356 | 52 |

Cold start includes downloads through CoreDNS rollout and the first pod
listing. We waited two more minutes, then measured ten minutes without
API requests. This finishes before the 900-second sleep timeout.
CPU sums the change in user and system time of all four vk8s processes
(VMM, idle proxy, layer server and mirror). Memory sums their macOS
physical footprints at the end of the window. Disk counts the private
executable, the entire .vk8s directory including downloads, the sparse
data disk's allocated blocks and the isolated kubeconfig, each once.

## Disk breakdown

| Allocated KiB | Release 1 | Candidate 1 | Candidate 2 | Release 2 |
| --- | ---: | ---: | ---: | ---: |
| Executable | 13,192 | 6,336 | 6,336 | 13,192 |
| Guest assets and host libraries | 205,432 | 205,432 | 205,432 | 205,432 |
| Layer store | 118,628 | 83,680 | 83,680 | 118,628 |
| Registry cache | 88,120 | 116 | 116 | 87,196 |
| Cluster state | 24,476 | 24,676 | 24,392 | 24,752 |
| Layer references and kubeconfig | 120 | 120 | 120 | 120 |

The candidate's default writer found libzstd on this Mac. The release
used LZ4. On a host without libzstd the candidate falls back to LZ4.
The earlier registry cleanup accounts for most of the disk difference
at this point in the cluster lifetime. The release also expires cached
blobs later. The pinned assets alone exceed the entire disk target.
Rebuilding guest disks locally does not change the files a normal
install downloads.

## Build and verification

The released v1.36.6-0c159773 Darwin arm64 executable matched our
baseline byte for byte. It was built from f13cee6. The changes through
75863d7 covered documentation, CI and test infrastructure. The
candidate used the runtime at 0005d7a, the default split `-Oz` build
in scripts/build-mac.sh and VMM pin 0x2324e729258ea5021b37b97947af4c3f.
A local Node launcher ran the Bend 2.0.40 JavaScript compiler with a
bounded heap during C emission. Both executable signatures verified.

| Executable | SHA-256 |
| --- | --- |
| Release | `3b00f2283cffe04c8142984b35c28c7317f9f1ba01340e4a85bbd03e304bdccc` |
| Candidate | `58f61d06c39a01a580b7c53d1d967b06cdda07bed4e5f598ddbb63a7db89c99b` |

We ran one VM at a time through scripts/isolated.sh, using separate
homes, kubeconfigs, private executables and isolated service ports.
A local resource guard monitored host pressure, memory, swap, process
count and VM count. After each window, readiness, 30 pod lists, new
pod IPv4 and DNS, and shared snapshot Usage passed. One batch of ten
lists on the candidate took 0.919 seconds. The other eleven batches
across both builds took 0.256–0.285 seconds. The system pods kept zero
restarts. Cleanup removed the test context, VM and background processes
before the next boot.

## Guest packaging for a future release

This offline check measures only compressed file sizes. The published
manifest used for every live run above is unchanged. The savings below
require a release built and pinned with the new guest packaging.

We ran the compression selection from scripts/guest/build.sh with the
Alpine 6.18.65-0-virt ARM64 kernel and sqfstar 4.7.5. We supplied no
compression options. The kernel supports SquashFS XZ and ARM64 decoding,
and the writer supports the ARM64 branch filter. The build chose 256 KiB
XZ blocks for the base and 1 MiB XZ blocks for roles. Missing kernel
configuration or a missing filter keeps the Zstd default.

We packed the same existing guest executable, modules, libraries and
Kubernetes v1.36.6 inputs with both codecs, including stripped CNI plugins
on both sides. The previous Zstd build used 256 KiB blocks at level 19.
File lengths include SquashFS padding.

| Image | Zstd KiB | XZ KiB |
| --- | ---: | ---: |
| base.img | 11,676 | 9,684 |
| node.img | 72,304 | 53,684 |
| control-plane.img | 74,084 | 54,032 |
| Total | 158,064 | 117,400 |

The three disks shrank by 39.71 MiB (25.7%). SHA-256 hashes of the
decoded `unsquashfs -pf` streams matched for each pair. The build also
verified the contents of every regular file in all six XZ role sets.
The node and control-plane images matched the previously booted
[1 MiB XZ pair](footprint-2026-12-11.md#xz-role-images) byte for byte.
That earlier development trial used 24 MiB more memory and 0.955
percentage points more CPU than its Zstd control. The effect on live
production defaults remains unmeasured until the new assets ship.

### AMD64 guest disks

The AMD64 build checks for the kernel's X86 decoder and the writer's
`x86` branch filter. The Alpine 6.18.65-0-virt configuration enables
SquashFS XZ, XZ decoding and X86 filtering. Its SquashFS module uses
the built-in XZ decoder and lists no module dependencies.

We compared the previous and current build defaults using the same
cached AMD64 guest executable, modules, libraries and Kubernetes v1.36.6
inputs. We stripped kube-router and the four CNI plugins as in
`fetch-assets.sh` for both builds.

| Image | Zstd KiB | XZ KiB |
| --- | ---: | ---: |
| base.img | 12,152 | 10,636 |
| node.img | 81,656 | 67,820 |
| control-plane.img | 84,112 | 69,680 |
| Total | 177,920 | 148,136 |

The three disks shrank by 29.09 MiB (16.7%). The initramfs files
matched byte for byte and the decoded `unsquashfs -pf` streams had the
same SHA-256 for each pair. A single full read through that tool with
one worker on the ARM64 Mac took 4.65 seconds for XZ versus 0.52 seconds
for Zstd across the three images. A guest reads only the blocks it needs.
AMD64 boot time, CPU and memory use remain unmeasured.

## Compact guest build

The guest build now splits the generated CPU code into twenty serial
compilations and packs the same static cells as the macOS host. Zig
0.17.1 translates `-Oz` to `-Os`, so the build passes `-Oz` through to Clang
as well. The compact executable omits unwind tables for generated C.
This can limit stack traces. Set `VK8S_SMALL_BUILD=0` for the previous
single-unit guest build.

For an offline ARM64 comparison we extracted the guest executable
from the verified `v1.36.6-0c159773` base archive. Its SHA-256 matched
the saved release executable. We compiled the saved release-era
`out/build/init.c` twice with the new recipe and Zig 0.17.1. The two
executables had the same SHA-256,
`c612c7618b0ac528dad1598aa26795ea50e35bb001f27698eb17db2177746935`.
Peak sampled RSS for compilation and linking was 939,008 and 981,040
KiB. These peaks exclude Bend's C emission.

We packed both executables with the same kernel modules, libraries,
certificates, scripts and ARM64 XZ defaults. Each extracted guest
matched its input and both initramfs files were identical.

| Component | Release executable | Compact executable | Reduction |
| --- | ---: | ---: | ---: |
| Guest ELF, bytes | 10,754,976 | 4,285,816 | 60.2% |
| Repacked base image, KiB | 9,232 | 8,560 | 7.3% |

The 672 KiB difference is for the base image alone. This comparison
uses saved generated code and excludes subsequent guest source changes.
The live table above still includes the published guest. The compact
guest has yet to boot in a VM or ship in a release.

## Compact Linux host build

The default Linux host build uses 32 serial compilations with Clang
`-Oz`, packed static data and separate storage for LAN buffers. It
skips the extra 8 GiB swap file used by the single-unit CI recipe.
Use `VK8S_SMALL_BUILD=0` for the previous single-unit build or
`VK8S_KEEP_SYMBOLS=1` for that build with symbols. Both retain normal
unwind tables for debugging.

The published ARM64 and x86-64 binaries came from `v1.36.6-0c159773`
and `v1.36.6-fe20fbe1` respectively. We checked them against their
release SHA256SUMS. Both contain debug information. The stripped column
uses `llvm-strip --strip-all` on those same files to separate out
the savings already available from removing symbols.

| Architecture | Published bytes | Stripped bytes | Compact bytes | Reduction from stripped |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 139,094,656 | 12,716,736 | 5,690,552 | 55.3% |
| x86-64 | 154,128,344 | 14,525,872 | 8,970,688 | 38.2% |

The compact column uses Zig 0.17.1 and the saved host C from the
82c372d benchmark with the pinned VMM. We applied the Linux X11 rewrite
before compiling. The ARM64 build script reproduced the helper's binary
byte for byte. Peak sampled compiler RSS was 954,688 KiB for ARM64 and
858,112 KiB for x86-64, excluding Bend C emission. Both ELF files
require only libc at startup and the newest imported glibc symbol
version was 2.36. We repeated the link with CI's Zig 0.14.1. The
ARM64 executable occupied 5,657,928 bytes and the x86-64 executable
occupied 8,987,072 bytes, with the same dependencies and glibc floor.

These are offline executable sizes across revisions. The Linux hosts
were cross-compiled on macOS and have yet to run on Linux. No savings
from this table enter the macOS cluster measurements.

## Host vCPU waits after the last complete measurement

The default macOS and Linux host builds adapt bend-vmm 35bd116 to the
published VMM pin. The build checks the generated effect's SHA-256 before
and after patching a temporary copy. Remove this backport when updating
to a pin with the fix.

Idle vCPU workers now wait for a request or a snapshot notification.
Previously each idle worker woke every 20 ms. After a run takes at least
200 µs, the next run skips the usual 40 µs spin. The host now resumes
spinning in two steps. One short reply allows 8 µs on the next run,
and two consecutive short replies restore 40 µs. A register operation
always uses the normal budget and leaves the run history alone.

Both threads check for a reply or request on every spin and sample
the clock every eight probes. The event loop stops draining the wakeup
pipe after a short read. New notifications still make it readable.

`python3 tests/vcpu_wait.py` exercises the generated worker with simulated
guest replies, including a snapshot arriving between checks. The tests
also count clock and pipe reads and verify stale notification handling.

An offline macOS ARM64 comparison used the same worker, real clock,
condition variable and pipe with a simulated guest. The control was
8fb2df1, which already skipped spinning immediately after a long run.
Delayed replies requested a 1 ms sleep. We alternated order over ten
pairs and report median process CPU and elapsed time per batch.

| Requests | CPU before → after, ms | Elapsed before → after, ms |
| --- | ---: | ---: |
| 250,000 register reads | 119.6 → 67.0 | 61.8 → 36.5 |
| 250,000 immediate runs | 172.3 → 136.0 | 90.4 → 68.5 |
| 800 runs alternating immediate and delayed | 34.3 → 22.0 | 610.6 → 610.9 |
| 400 delayed runs | 10.9 → 13.5 | 604.6 → 603.5 |

Delayed runs alone cost more CPU in the short test. In a separate
eight-pair check with 1,200 delayed runs per batch, median CPU was
29.5 ms before and 29.8 ms after. Scheduling noise affects these
timings. No hypervisor or Kubernetes process was running. The complete
cluster measurements above predate both changes.

## Disk I/O after the last complete measurement

The same build patch includes bend-vmm 116e5f6. It joins consecutive
guest buffers in address order for disk, shared layer and filesystem
transfers. A request that becomes a single buffer can use `pread` or
`pwrite`. On macOS, the VMM records only pages actually written by a
read or zero fill for later remapping. `python3 tests/disk_iov.py` checks
short transfers, EOF, zero fill, overlapping ranges and ordering.

We compared the disk read effect before and after this change on the
ARM64 Mac with Clang `-Oz`, a warm local file and simulated guest buffers.
Each sample read the same 128 KiB 8,192 times after an equal warmup.
The table gives median process CPU time across eight samples per version
in alternating order. Both versions used the real macOS page tracking
code. The benchmark excludes VM execution and request decoding.

| Buffers per read | Previous ms | Revised ms |
| --- | ---: | ---: |
| 1 | 22.31 | 23.27 |
| 8 adjacent | 23.64 | 22.38 |
| 32 adjacent | 26.59 | 24.22 |
| 256 adjacent | 50.92 | 26.27 |
| 32 in reverse order | 26.31 | 25.90 |
| 256 in reverse order | 48.30 | 49.96 |

The largest gain was on long runs of adjacent buffers. The single-buffer
and reverse-order cases showed small changes in both directions. The
frequency of each layout in an awake cluster remains unmeasured.

## Tracking host writes to guest memory

The default compact host includes bend-vmm a187f31. On macOS, the VMM
remaps guest pages written by the host to remove a duplicate physical
memory charge. Previously a failed remap cleared its marks and counted
the range as settled. The VMM now counts only successful remaps and
restores failed ranges for the next scheduled pass. This adds no timer
or immediate retry. A later successful balloon replacement can still
clear those marks. Linux keeps its existing behavior.

The scanner skips gaps and consumes a run of set bits at a time,
combining runs across 64-bit words. `tests/ram_settle.py` simulates
failures, a competing device write during a remap, subsequent balloon
releases, single pages, alternating pages and a partial final word.
In a separate macOS test, 20 passes using the real remap call preserved
the contents of a private 201-page mapping and counted 199 marked pages
each time. The next pass with no writes returned zero.

For the scan alone, we used a 2 GiB guest bitmap with 16 KiB pages,
Clang `-Oz` and a stub in place of the remap syscall. Values are median
process CPU milliseconds per 1,000 passes over seven alternating pairs
on macOS ARM64, including setting the bits.

| Marked pages | Previous ms | Revised ms |
| --- | ---: | ---: |
| None | 2.009 | 0.901 |
| One page in every 16th word | 8.601 | 1.068 |
| All | 60.731 | 1.989 |
| Every other page | 61.385 | 66.842 |

The alternating pattern is slower. These timings exclude the kernel
work and cannot predict whole-VM CPU use. No remap failure rate was
measured in a running cluster.

## Returning guest memory after the last complete measurement

The default host build also includes bend-vmm 4d4569e and 48ea405.
The host merges ranges within one balloon report before rounding
inward to whole host pages. On a 64 KiB host, four adjacent 16 KiB
ranges can now release a page together. Ranges from separate reports
stay separate because the guest can reuse pages between reports.

On macOS, replacing a page with fresh memory also clears the record
that it needs remapping after host writes. Failed replacements keep
that record. Later writes mark the page again. The tests in
`tests/ram_release.py` and `tests/ram_settle.py` check these cases
against page bitmaps, including overlapping ranges and gaps.

An offline macOS ARM64 check used a 1 MiB private mapping, real
anonymous page replacement and simulated hypervisor and settling calls.
Each of 256 reports followed writes to 32 pages of 16 KiB each.
The table gives median process CPU time across eight samples per version
in alternating order, with Clang `-Oz`.

| Report order | Previous ms | Revised ms | Release calls per report, before → after |
| --- | ---: | ---: | ---: |
| Adjacent | 9.94 | 4.81 | 32 → 1 |
| Adjacent in reverse | 11.11 | 5.02 | 32 → 1 |
| Every other page | 10.40 | 11.21 | 32 → 32 |

Both versions left zero resident pages in the test mapping. The
fragmented case took longer with the new bookkeeping. The simulated
settling calls dropped from one per adjacent report or 32 per fragmented
report to zero. The timing excludes the cost of real settling calls. Whole-cluster memory and CPU effects remain unmeasured.

## Event loop after the last complete measurement

The default host and guest builds use 256 bytes of stack space for
the read and write sets when the highest file descriptor is below
1,024. Larger sets still use the heap. After handling worker completions,
the poller skips rebuilding the waiting queue if no other descriptors
are ready and no deadline has expired. The build checks the SHA-256
of Bend 2.0.40's generated wait function and leaves other versions alone.
Run `python3 tests/io_wait.py` for the queue and descriptor boundary tests.

An offline macOS ARM64 test compiled the generated poller with Clang
`-Oz`. Each sample ran 200,000 nonblocking polls with all waiters
listening to the same pipe. The pipe was either empty or continuously
readable. Ready waiters were put back on the queue after each poll.
These are median process CPU times over eight samples per version.

| Waiters | Empty, previous ms | Empty, revised ms | Ready, previous ms | Ready, revised ms |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 50.48 | 44.73 | 47.80 | 45.98 |
| 8 | 52.47 | 45.37 | 57.35 | 47.85 |
| 64 | 104.63 | 78.86 | 113.38 | 107.71 |

Across the six cases the poller made zero heap allocations for descriptor
sets, down from 1.2 million. This measures the cost of polling. The test
does not establish how often an idle cluster polls or how much memory
it retains. The guest change requires newly published assets.

## Hibernation and snapshot files after the last complete measurement

The default host build backports bend-vmm 327d16d, 9c7935b and 721ec17.
The writer checks each host page within a 64 KiB probe. It skips untouched
anonymous pages on macOS and preserves clean pages in an incremental
snapshot. Within changed pages it separates zero ranges at 4 KiB
boundaries and batches adjacent writes up to 1 MiB. On an existing file,
it frees the blocks for zero ranges or writes zeros when the filesystem
cannot free them. The file layout and logical size stay the same.

The following offline comparison used the generated writer before and
after the backport on macOS ARM64 with APFS, Clang `-Oz` and 2 MiB of
private memory. Each sparse case set the last byte of every 64 KiB to
a nonzero value. The incremental case started with a fully allocated
file and changed all other bytes to zero. We checked every output byte.
CPU times are medians over eight samples per version and exclude fsync
and verification.

| Input | Allocated KiB before → after | Writer CPU µs before → after |
| --- | ---: | ---: |
| Fresh, dense | 2,048 → 2,048 | 327 → 170 |
| Fresh, sparse | 2,048 → 128 | 462 → 285 |
| Incremental, dense | 2,048 → 2,048 | 192 → 117 |
| Incremental, sparse | 2,048 → 128 | 245 → 1,310 |

In the fresh sparse case, 512 KiB of the input mapping was resident
after the save, down from 2,048 KiB. Reclaiming the many short zero
ranges in the incremental case cost more CPU. `python3 tests/ram_write.py`
also checks short writes, failed updates, a changed RAM offset, fallback
when hole punching fails and simulated Linux page states.

These are synthetic checks. An awake cluster has no hibernation file
before its first sleep. The earlier [sleeping disk trials](footprint-2026-12-11.md#follow-up-on-sleeping-disk)
used development builds. Neither result enters the awake benchmark.

## macOS host file cache for shared layers

The default macOS host asks the OS to avoid keeping another copy of
layer images in its file cache. The writer uses `F_NOCACHE` together
with `F_NODIRECT` so small unaligned writes can still be buffered.
It still syncs the completed image before publication. Pack reads use
`F_NOCACHE` on regular files. These hints apply to individual open
descriptors. They leave unrelated files and pre-existing cached data
alone.

An offline APFS test on the ARM64 Mac used the 28 v1.36.6 system layer
tars. We compiled the same saved Bend image writer with each version
of the file creation function and used the corresponding generated VMM
pack reader. For each new image we measured host file residency with
`mincore` immediately after writing and again after reading the entire
file in 128 KiB requests. We then compared file hashes and writer
reports. All matched. Values are medians of four runs per version,
alternating the order across pairs.

| Metric across 28 layers | Previous | Revised |
| --- | ---: | ---: |
| File cache after writes, KiB | 83,776 | 56 |
| File cache after reads, KiB | 83,776 | 96 |
| Writer and reader process CPU, s | 1.484 | 1.517 |
| Writer elapsed, s | 1.124 | 1.147 |
| Reader elapsed, s | 0.097 | 0.175 |
| Image bytes | 85,573,632 | 85,573,632 |

File residency includes partially used 16 KiB host pages. The values
sum per-image observations. They measure reclaimable file cache and
cannot be subtracted from the physical process footprint in the awake
benchmark. Reading from storage took longer and repeated reads can
cost more. Elapsed times include process launches and exclude downloads
and tar decompression. No VM was involved.

## Linux host file cache for shared layers

The default Linux writer asks the kernel to release clean pages from
each new layer with `POSIX_FADV_DONTNEED` after a successful sync and
before publication. The request is advisory. Repeated reads may cost
more storage I/O.

On glibc builds with `preadv2`, the VMM requests `RWF_DONTCACHE` when
reading regular files through the layer pack. A kernel or filesystem
that rejects the hint gets a normal read immediately. Subsequent reads
skip the hint until the file is reopened. Ordinary disk and shared
filesystem requests keep their existing cache behavior.

The offline tests exercise rejection and reopening with simulated
system calls. The Linux ARM64 and x86-64 builds of the host runtime
both emitted the two calls, and the I/O test linked for both targets.
No live Linux cache or whole-cluster reduction has been measured here.

## Initial Bend heap allocations after the last complete measurement

The default compact builds now allocate fresh chains of small objects
in 1 KiB batches while the Bend heap is below 1 MiB. Previously each
worker could touch 32 KiB for the first object of each small size class.
Recycled chains, large objects and the worker count are unchanged.
Larger heaps return to the original batch size to limit contention.

We compared native macOS ARM64 layer writers built with clang `-Oz`
and the default runtime pool of 15 workers on this machine. Six rounds
alternated the order of the builds. Each round launched a new process
for each of the 28 v1.36.6 system layers. CPU sums the process times
and peak RSS takes the largest process reading per round. Values are
medians. Every writer report and image SHA-256 matched.

| 28 layers | Previous | Adaptive |
| --- | ---: | ---: |
| Peak writer RSS, KiB | 20,696 | 19,856 |
| Largest Bend heap high-water counter, 1 KiB pages | 9,921 | 9,008 |
| Writer CPU, s | 1.459 | 1.448 |
| Elapsed, s | 1.158 | 1.153 |
| Image bytes | 85,573,632 | 85,573,632 |

With 32,000 entries in one layer, keeping 1 KiB batches throughout
raised median CPU from 2.214 to 2.304 seconds. In four follow-up
rounds, the adaptive build used 2.232 seconds versus 2.231 for its
control, with identical output. These offline tests measure cold
image creation. They do not measure awake cluster memory or idle CPU.
The guest build change reaches installed clusters after a guest release.

## File decompression after the last complete measurement

The default macOS and Linux host builds use a 128 KiB input buffer
and a 256 KiB output buffer when decompressing a layer or a snapshot.
Together these request 384 KiB per active file, down from 5,248 KiB.
The output includes room for a full 128 KiB Zstd block. The build
also fixes a decoder error when the last Zstd frame ends exactly at
the end of the buffer. A second call with no input could otherwise
make the decoder report that a complete stream ended early.

We ran the native probe in `tests/compact_unz.py` on macOS ARM64 with
clang `-Oz` and the default worker pool. We alternated the order over
eight pairs, starting one process per compressed system layer. Each
round decompressed the 28 distinct v1.36.6 blobs to 272,065,536 bytes.
All reported sizes and SHA-256 hashes matched the expected layer
diffIDs and file sizes. We independently hashed the written files in
the first round. Values below are medians across rounds.

| 28 layers | Previous | Smaller buffers |
| --- | ---: | ---: |
| Largest process peak RSS, KiB | 11,120 | 6,224 |
| Total process CPU, ms | 401.1 | 406.5 |
| Total elapsed, ms | 451.9 | 460.5 |

These are offline measurements of decompression, hashing and file
output. They exclude downloads and SquashFS packing. The peak RSS
reduction cannot be subtracted from the idle VM footprint.

## Sparse guest writes after the last complete measurement

The compact host can skip a zero write of at least 128 KiB when the
offset and size are 4 KiB aligned and the entire range is already a
hole in a writable regular disk image. It checks the guest buffers,
`SEEK_DATA`, the file length and access mode. Existing data, writes
past EOF, short I/O tests and filesystems without hole reporting
continue through the ordinary write path. This leaves the separate
virtio write-zeroes and discard operations intact.

An offline macOS ARM64 test compared the generated transfer code at
4c57bec with this change. Each trial wrote 512 consecutive 128 KiB
requests to a 64 MiB APFS file, synced it, checked its allocated
blocks and read back every byte. The table gives medians over four
pairs, alternating the order. The CPU timing includes preparing the
write buffers and syncing the file. It excludes setup and read-back.

| Workload | Allocated MiB before → after | Process CPU ms before → after |
| --- | ---: | ---: |
| Zeros into holes | 64 → 0 | 7.20 → 4.92 |
| Nonzero data into holes | 64 → 64 | 6.03 → 6.13 |
| Zeros replacing existing data | 64 → 64 | 5.65 → 7.21 |
| Alternating zero and nonzero into holes | 64 → 32 | 6.21 → 9.34 |

Checking for holes can cost CPU when a write still has to run. The
frequency of qualifying writes in a default cluster is unmeasured.
Small writes bypass the check.

The disk and RAM snapshot writers also share a single 64 KiB zero
buffer in loader-provided storage. Compiling the first of 128 parts
of a saved macOS host with clang `-Oz` reduced the constant section
from 502,712 to 302,008 bytes. Code grew by 312 bytes. The object
size change does not establish a signed executable or VM disk saving.

## String table packing after the last complete measurement

The compact host and guest builds now store a common character and
its link to the previous string cell in one byte. Other string links
use a three-byte table offset after a marker when the offset fits.
The compiler still evaluates other expressions as C literals. Decoding
goes straight into the original Bend heap at startup. The expanded
heap size is unchanged.

We compared the tables from the saved 82c372d macOS host and the
release-era guest C used above. Both decoders reproduced every
original word in a separate verification build. The timing test
compiled each table and decoder with clang `-Oz` on macOS ARM64,
alternated execution order over twelve pairs and timed 600 warm
decodes per process. Times are median process CPU per decode.

| Table | Words | Packed bytes before → after | CPU µs before → after |
| --- | ---: | ---: | ---: |
| Host | 141,709 | 193,477 → 106,648 | 64.4 → 53.8 |
| Guest | 89,495 | 133,815 → 74,832 | 40.5 → 34.4 |

With the same 128-part object check as the sparse writer, the host
constant section shrank by 86,832 bytes and code grew by 84 bytes.
These measurements exclude linking, signing, guest compression and
VM startup. A new guest release is required for the guest change.

## Fresh macOS asset installs after the last complete measurement

The default release installer now asks macOS to compress three files
after archive verification and extraction. The existing shell installer
uses ditto because Bend has no filesystem compression effect.
It compares each copy with
the original before publishing it. Existing installs stay untouched.
No flag is needed. Sparse disks and compressed images bypass this step.

On APFS, the generated installers used the pinned ARM64 release archives
from v1.36.6-0c159773 over a local file URL. Four runs per case alternated
the order of the normal installer and a control with ditto unavailable.
All runs gave the same allocated sizes in KiB.

| File | Control | Default |
| --- | ---: | ---: |
| vk8s.cpio | 1,328 | 804 |
| libcrypto.3.dylib | 4,584 | 2,376 |
| libssl.3.dylib | 864 | 408 |
| Total | 6,776 | 3,588 |

Installing these three files saved 3,188 KiB at a one-time cost of
125 ms more CPU time on average (151 to 276 ms). Mean elapsed time
rose from 257 to 356 ms without network transfer. Memory-mapped bytes
matched the originals, both library signatures passed strict verification,
and loading libssl and creating a TLS context succeeded. This test
measured only installation. The d10cfd2 run above includes this change.

Run `python3 tests/asset_compression.py` for offline checks with synthetic
archives, including failed compression and mismatched output.

## Idle compaction diagnostic, 2026-12-15

These runs included a hostPID observer pod and are excluded from the
production table. Every three seconds it read guest uptime, PID 1's
user and system ticks, buddy counts and `pgmigrate_success`. On the
published v1.36.6-0c159773 guest at 307.60 seconds, only 62 free pages
(248 KiB) were in blocks smaller than the reporting unit. Over the next
six seconds PID 1 consumed 1.34 CPU seconds and Linux migrated 13,853
pages. Summed host physical footprint was about 1,049 MiB before the
pass and 1,058 MiB nine seconds later. Host samples were aligned to
approximate VM startup. We saw no immediate net memory saving.

We also booted two local builds sequentially with the same host, kernel,
initramfs, Kubernetes v1.36.6 node disk and Kine control-plane disk.
Only the guest base image changed. Both reached API, node, CoreDNS and
kube-proxy readiness. The table covers the first idle compaction window.

| Guest policy | Guest uptime (s) | PID 1 CPU (s) | Pages migrated |
| --- | ---: | ---: | ---: |
| Previous | 299.46–323.50 | 1.40 | 16,022 |
| Check fragmentation | 299.79–323.81 | 0.01 | 0 |

Fragmentation differed between boots. The previous guest went from
1,074 small-block pages at 311.48 seconds to 1,012 at 314.49 seconds,
straddling the new 1,024-page threshold. The updated guest had only
37–39 such pages throughout the window. One pass per build cannot
establish average CPU savings or memory behavior after a pod burst.
See [M4](footprint-decisions.md#m4-idle-memory-compaction-srcguestplanbend-plancompact_turn).

## CoreDNS layer packaging experiment on ARM64

The published guest used 18,759,680 bytes for the final CoreDNS 1.14.2
SquashFS layer. Packing the same Docker Hub blob at build time with
XZ, 1 MiB blocks and the ARM64 branch filter produced 11,636,736 bytes.
That saves 6.79 MiB (38.0%) on this layer. Both images produced the
same SHA-256 from `unsquashfs -no-progress -pf /dev/stdout`, including
the root, executable, timestamps, ownership and file capability.
The host can publish this image directly into the layer store when
the release pins it. Existing cache entries stay in place until eviction.

This is an isolated file comparison. The production figures above still
use the published release. Startup time, guest CPU and memory effects
need a full run with the new release.

### Avoiding a duplicate download on a cold pull

We booted the local ARM64 candidate `v1.36.6-79472d58` at `9673361`
using a file mirror of its archives. The layer server published the
11,636,736-byte CoreDNS image in 145 ms. Its expiry hint found no
registry blob. The image cache then finished downloading the
20,041,647-byte gzip blob and recorded a fresh last-use time. This
left both copies on disk.

The mirror now skips speculative requests for that precise blob digest
when the ARM64 manifest includes the CoreDNS archive. A direct GET
still fetches and caches the original bytes. This also applies when
the layer download fails, a different codec is requested or the host
doesn't use prepacked layers. Those paths may wait longer for the
first GET. Published manifests without the archive keep their existing
prefetch behavior.

We ran the two macOS hosts sequentially against the TLS registry in
`tests/stub_registry.sh` with the same candidate pins. A synthetic
manifest named the real CoreDNS gzip blob and a small unrelated layer.
Both hosts fetched the config and the small layer. Two seconds later
the Docker Hub blob directory occupied 19,600 KiB before the change
and 24 KiB after it. Only the original host had requested the CoreDNS
blob. A subsequent direct GET returned the full original file on both
hosts, and both cached copies matched the input byte for byte.

Two local boots used the same staged guest archives. The node, CoreDNS
and kube-proxy reached readiness and both installed the exact packed
layer. About half a minute after launch, the image cache occupied
20,388 KiB before the fix and 812 KiB after it. The difference was
19,576 KiB, or 19.12 MiB. The tests used isolated homes, an observer
pod and a local archive mirror. The safety guard stopped each test
when another VM started. Neither reached the ten-minute trim, so these
observations cover startup only and do not enter the production table.

## Startup trim on a staged ARM64 guest

At `59a2122` the guest schedules one extra trim at supervisor tick 95,
between memory reclaim passes. The periodic schedule still starts at
tick 600. On macOS ARM64 we used a fresh isolated home, the local
`v1.36.6-040948d0` archives and a signed host with SHA-256
`978149f4efeedef9f420b32ba5c48dc9025b3d75fc62530465dec4368063df8e`.
The kernel, initramfs, node, control-plane and DNS images matched the
previous staged guest byte for byte.

We sampled allocated KiB with `du -sk` every five seconds until the
guest logged a successful journal checkpoint and discard. These two
samples bracket the pass in the same boot. The home includes the data
disk and excludes the 4,832 KiB executable.

| Sample | Data disk, KiB | Home, KiB | Home plus executable, MiB |
| --- | ---: | ---: | ---: |
| Last sample before trim | 13,312 | 89,584 | 92.20 |
| First sample after trim | 7,188 | 83,464 | 86.23 |

The node, CoreDNS and kube-proxy reached readiness. We ran
`kubectl explain pod.spec` and created a ConfigMap before trim, then
verified its UID and value, patched it and read the change back.
Both system pods had zero restarts and the API returned ready.
The mirror had no duplicate DNS blob. Two earlier attempts stopped
when another VM started. This startup check excludes subsequent journal
growth and uses unpublished assets, so it is outside the production table.

## ARM64 guest memory breakdown, 2026-12-16

We booted the locally staged `v1.36.6-2f986adf` twice on macOS with
isolated homes and ports. The signed host had SHA-256
`2136cf8dd820a9b0a59124338699e8aaeabc54edf60561d988ca9344bcee56ab`.
The local mirror supplied unpublished assets from before the OpenAPI
cache change at `25c3830`. These diagnostics are outside the production
comparison. Both boots used `vk8s create one` with automatic sleep.

Two minutes after system rollout, before starting the observer, the
four host processes together occupied 626.22 and 639.85 MiB physical
memory. After the first journal checkpoint the home and executable
occupied 83.58 and 83.56 MiB of allocated disk. Each sample came from
the nearest host process measurement within one second of the disk
check. The short interval includes startup cleanup.

We then ran a disposable hostPID pod and mapped the shared executable
read-only with PROT_NONE. We counted resident 4 KiB pages with mincore
and matched their offsets to the ELF sections of the same Linux build.
Section boundaries can share a page. The total counts each page once.

| Guest pages, MiB | File size | Resident A | Resident B |
| --- | ---: | ---: | ---: |
| Machine code | 51.36 | 41.61 | 41.73 |
| Read-only data | 22.22 | 19.80 | 19.84 |
| Go runtime tables | 51.42 | 30.50 | 31.18 |
| Of which function names | 19.03 | 6.42 | 6.59 |
| Entire shared executable | 126.63 | 92.51 | 93.64 |

The first harness stopped after collecting the page vector because it
compared the padded output of `wc -c` as text. After a numeric check
the second run also read guest memory counters, removed the observer
and passed readiness, `kubectl explain pod.spec` and ConfigMap creation
and readback. CoreDNS and kube-proxy reported zero restarts.

With the observer running, Linux reported 258,024 KiB anonymous,
218,404 KiB cached and 28,584 KiB slab memory. The largest anonymous
shares from `smaps_rollup` were the API server (81,116 KiB), controller
manager and scheduler together (46,492 KiB), kubelet (25,632 KiB)
and containerd (23,736 KiB). Anonymous memory alone came within
12 MiB of the 263.7 MiB host target. File caching improvements alone
cannot close the gap at these process sizes.

For comparison we decoded all 127 XZ blocks of the shared executable
in the newer `25c3830` node image and checked them against the Linux
ARM64 build byte for byte. They occupied 20,725,912 bytes. Blocks
entirely within the function name table occupied 1,005,156 bytes,
or 1,210,124 bytes including both boundary blocks. The corresponding
range for the whole Go runtime table section was 7,635,504 to
8,225,840 bytes. Removing names would have limited disk benefit
and would make stack traces harder to interpret.

### Longer staged boot

In a third boot we collected one host sample per minute without
starting the observer. After the two-minute settle the same four PIDs
accumulated 13.98 CPU seconds over 481 seconds (2.91% of one core).
The VMM accounted for 13.97 seconds. Physical memory ranged from
614.91 to 631.67 MiB at the sample points. The home plus executable
grew from 83.55 to 84.10 MiB, then fell to 83.49 MiB after the
second successful journal checkpoint. At that pass FITRIM reported
zero bytes trimmed and the writable disk fell from 7,796 to 7,176 KiB.

The safety monitor stopped the run when another VM started. It
confirmed that no test processes remained. This covers eight of the
planned ten idle minutes and cannot establish a production result.

### Full awake interval with idle queue timers stopped

We staged `v1.36.6-ba29f69f` locally using the node disk from
`114aa1f` and the other guest inputs from `v1.36.6-2f986adf`.
The signed Darwin ARM64 executable had SHA-256
`7b5089d756c4cfc3ae7e29ec232d747006d1f5b9b5fde9af3e1d933ca3843c74`.
The new node disk includes the OpenAPI v3 cache, deferred route
trace formatting and client-go queue timer changes. The host
downloaded pinned archives from a local mirror in an isolated home.
We checked the attached disks and compared the installed node image,
kernel and CoreDNS layer byte for byte with their build outputs.
This guest is unpublished and excluded from the production table.

We ran `vk8s create one` with automatic sleep enabled. Two minutes
after system rollout, we started a ten-minute sample. The four PIDs
remained the same. Their summed CPU time rose from 16.48 to 29.10
seconds over 601 seconds. We sampled macOS physical footprint via
`proc_pid_rusage` and allocated disk via `du -sk`. Disk includes the
home and the executable. No observer pod ran during the measurement.

| Metric | Staged sample | 80% target |
| --- | ---: | ---: |
| Physical memory at end, MiB | 629.11 | 263.70 |
| CPU, % of one core | 2.100 | 1.7519 |
| Allocated disk at end, MiB | 82.92 | 87.83 |

Minute samples ranged from 605.96 to 629.11 MiB physical memory
and 82.86 to 84.12 MiB allocated disk in the measurement window.
Both journal checkpoints completed. The writable disk occupied
7,360 KiB at the end. Another VM on this Mac had brief CPU bursts.
Two earlier boots stopped during settling when the host activity
guard fired. One completed run cannot isolate the effect of timers.

We repeated the procedure with the earlier staged
`v1.36.6-2f986adf` guest. The guard stopped that comparison when
another VM started. Over the first 180 seconds after settling in
each boot, CPU time was 5.07 seconds for the earlier build and
3.96 seconds for the newer one. This is a short comparison of
different builds under different background loads.

After the idle sample CoreDNS and kube-proxy had zero restarts.
Readiness, `kubectl explain pod.spec` and ConfigMap creation and
readback passed. We created a Deployment using the cached pause
image, waited for rollout and scaled from one to two replicas.
Both pods were ready with distinct IPv4 addresses. We deleted the
Deployment and checked readiness again. Cleanup left no test processes.

## Repeating the default benchmark

From the repository root on macOS, with out/vk8s built, run

```sh
scripts/isolated.sh --home "$(mktemp -d)" scripts/bench/lightest.sh vk8s
```

The benchmark uses the same bare create and two-minute settle followed
by ten awake minutes. It measures nginx startup after the idle window.
The runs above used the functional checks instead. The benchmark drops
inherited vk8s tuning and local asset overrides. Use the separate
`vk8s-local` profile for development assets and explicit VM sizes.

## Startup file reclaim on ARM64, 2026-12-16

We booted the staged `v1.36.6-ba29f69f` again on macOS ARM64.
After system rollout a disposable hostPID observer sampled
`/proc/uptime`, `/proc/meminfo` and `/proc/vmstat` every five seconds.
An access check for the root cgroup through PID 1 failed. No manual
reclaim ran. Host samples are the closest summed physical footprint
of the four vk8s processes, with about a second of alignment uncertainty.
These diagnostics include the observer and use unpublished assets.

| Guest uptime, s | Cached, MiB | Mapped, MiB | File pages reclaimed | File refaults | Host, MiB |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 54.92 | 326.6 | 212.0 | 0 | 0 | 782.0 |
| 59.98 | 88.1 | 67.5 | 68,921 | 4,041 | 782.0 |
| 64.99 | 202.2 | 118.9 | 68,921 | 35,037 | 663.7 |
| 85.00 | 210.6 | 129.5 | 68,921 | 37,417 | 649.0 |
| 130.06 | 213.2 | 132.6 | 68,921 | 38,185 | 653.7 |
| 135.07 | 173.2 | 136.9 | 68,921 | 39,734 | 660.5 |
| 165.08 | 173.2 | 136.9 | 68,921 | 39,734 | 628.7 |
| 185.11 | 173.3 | 136.9 | 68,921 | 39,734 | 628.8 |

Linux scanned 98,369 file pages and reclaimed 269.2 MiB in one pass.
Within 30 seconds the guest counted 37,417 refaults (146.2 MiB in
4 KiB pages). The first interval alone exceeded the 2,560-page
backoff threshold. There were no further file scans during observation.
The later 40 MiB drop in Cached coincided with the one-time executable
cache hints at supervisor tick 120. File refaults are page counts,
so they cannot tell us how many compressed bytes crossed the disk.

Readiness, OpenAPI field help, ConfigMap creation and readback, and
scaling a Deployment from one replica to two passed after sampling.

### Smaller SquashFS blocks on the node disk

We repeated the observer run with two more staged builds from
`114aa1f`. We repacked just the node image with the ARM64 BCJ
filter, XZ and one sqfstar worker, using `xz` and `xz-64k` in
`scripts/guest/mksqfs.sh`. All 16 entries matched on names, owner,
mode, timestamp, link targets and decoded file contents. We excluded
directory lengths from the comparison. The kernel, initramfs, base
image, control-plane disk and DNS layer matched byte for byte.

Each signed host used its own release manifest and a private mirror.
We checked the attached disks and local pod networking after
`vk8s create one`. A separate direct asset path boot lacked that
networking marker and was excluded. Samples at about 185 seconds
of guest uptime follow the executable cache hints in all three boots.

| Staged v1.36.6 suffix | Block size | Node image bytes | File refaults | Cached, MiB | Mapped, MiB | Host, MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ba29f69f | 1 MiB | 35,454,976 | 39,734 | 173.3 | 136.9 | 628.8 |
| 3c2b5fcc | 256 KiB | 38,006,784 | 37,386 | 176.3 | 138.5 | 624.0 |
| 52757111 | 64 KiB | 42,409,984 | 36,023 | 179.0 | 139.0 | 624.2 |

Smaller blocks reduced refault counts, but both guests retained
more mapped and cached memory. The host samples differ by less than
5 MiB with one boot each. We kept 1 MiB blocks to avoid spending
2.43 or 6.63 MiB of extra disk for an uncertain memory saving.
All three boots passed the same functional checks. CoreDNS and
kube-proxy reported zero restarts. Cleanup left no test processes.

### Idle scheduling in the staged guest

A separate boot of `v1.36.6-ba29f69f` used the same hostPID observer.
After rollout and another 145 seconds, one exec sampled Linux
`/proc/stat` and every readable `/proc/PID/task/TID/schedstat` twice.
The shell saved both samples in the pod before returning them.
Guest uptime went from 166.12 to 316.14 seconds. We matched threads
by PID and TID, then grouped by the process name from `/proc/PID/stat`.

| Linux process name | CPU time, ms | Times scheduled |
| --- | ---: | ---: |
| kubelet | 674.19 | 9,738 |
| kube-apiserver | 436.76 | 4,585 |
| kine | 315.91 | 1,569 |
| containerd | 286.99 | 6,836 |
| kube-controller | 246.87 | 8,060 |
| vk8s-guest | 138.32 | 410 |
| coredns | 109.35 | 2,199 |
| vk8s-init | 104.56 | 1,190 |

Kubelet and containerd together consumed 36.6% of the 2.628 CPU
seconds attributed to matched threads. The sample misses short-lived
threads. Linux reported 73,837 context switches, 56,863 interrupts,
1.39 seconds of user time, 0.92 seconds of system time and 0.45 seconds
of softirq time.

Over the enclosing 151 seconds the four macOS process CPU counters
from `ps` rose by 4.80 seconds. The VMM accounted for 4.79 seconds.
Its two vCPU threads accounted for about 4.58 seconds on `ps -M`
and its main thread about 0.19 seconds. The host and guest counters
overlap. This interval includes probe overhead. Both system pods
had zero restarts and the API returned ready after observer removal.

### Startup mapping windows on ARM64

Linux can populate several adjacent page table entries on a single
file fault. To isolate the cost we booted six 512 MiB, one-vCPU VMs
with the staged Alpine kernel, base disk and initramfs and the node
image from `85882bc`. The two disks were read-only. Each boot used
a private initramfs extension. Run this diagnostic on macOS ARM64 with

```sh
scripts/bench/guest-window.sh "$vk8s" "$kernel" "$cpio" "$base_img" "$node_img"
```

The probe sets `fault_around_bytes` in the test guest and starts
kube-apiserver, kube-controller-manager, kubelet and kube-proxy with
`--help`. It stops each process at its first output and keeps all four
alive. We count each present file page of the shared executable once
by offset, excluding private copies. We separately group the guest
physical frame numbers into aligned 16 KiB regions. These are the
regions those pages touch. Other data can share them, so freeing a
region's file pages need not reduce the Mac's physical footprint.

| Window | File pages, KiB | 16 KiB regions, KiB | Minor faults | Major faults |
| ---: | ---: | ---: | ---: | ---: |
| 64 KiB | 79,584–79,908 | 82,944–82,976 | 21,272–21,458 | 93–94 |
| 16 KiB | 53,380–53,628 | 61,232–63,792 | 29,567–29,697 | 92–93 |
| 4 KiB | 33,292–33,356 | 54,208–54,336 | 49,092–49,173 | 92–95 |

Each range covers two fresh boots in ABC CBA order. Fault counts
sum the four processes and include their other mappings.

The 16 KiB window reduced mapped bytes while increasing minor faults.
The 4 KiB window increased minor faults further. In an
[earlier full-cluster trial](footprint-2026-12-11.md#ten-minute-awake-measurements)
a 4 KiB window reduced guest cache while host CPU and physical memory
rose. These startup samples exclude steady-state requests and do not
establish a production gain. The default stays at 64 KiB.

### Physical memory after free-page reporting

We repeated the six boots with the guest balloon driver loaded and
free-page reporting at order 2, as in the production VM. This is now
the setup in `scripts/bench/guest-window.sh`. The table above came
from the original probe in `9a4e39f` without reporting. The two
experiments use the same executable and command sequence.

After pausing the four commands, the probe asks Linux to drop
unmapped pages of the executable. It then leaves all four processes
in place for eleven seconds. On macOS ARM64 we sampled the VMM's
`ri_phys_footprint` at that point and every second through second nine.
The final samples arrived 9.000–9.010 seconds after the first.
CPU seconds include VM startup, the idle interval and poweroff.

| Window | Initial KiB | KiB at 9 s | VMM CPU seconds |
| ---: | ---: | ---: | ---: |
| 64 KiB | 292,336–293,088 | 235,648–236,880 | 1.712–1.729 |
| 16 KiB | 291,936–293,296 | 215,168–218,928 | 1.745–1.748 |
| 4 KiB | 292,368–294,400 | 208,496–209,904 | 1.741–1.755 |

At nine seconds the 16 KiB window averaged 18.77 MiB below the
64 KiB window. Its mean CPU cost rose by 0.026 seconds per boot.
The 4 KiB window saved another 7.66 MiB. These VMs only reached
command help. They exclude the work of running a cluster, subsequent
faults from requests and other host services.

### Mapping windows with API traffic

We ran kube-apiserver and Kine together in a fresh 512 MiB Linux
ARM64 VM for each sample. The signed host from the local `b024073`
build booted the kernel and base disk used above, the `85882bc` node
image and the matching control-plane disk. Each boot used one vCPU,
order 2 free-page reporting and three read-only disks. A temporary
initramfs started Kine with SQLite in guest RAM, a Unix socket and
the API server with its watch cache disabled. Only loopback was up.
An authenticated client waited for readiness, listed namespaces
100 times and checked for PodSpec in the OpenAPI v2 and core v1
OpenAPI v3 documents. All 14 boots passed final readiness and powered
off cleanly. The tests omit the controller manager, scheduler, node
services, user pods and persistent disk.

The guest requested `POSIX_FADV_DONTNEED` on both executables after
the requests. In the first two comparisons it also issued that hint
at readiness and waited eleven seconds before the requests. The
last comparison omitted the first hint and waited two seconds.
We measured VMM physical memory nine seconds after the last hint
and CPU time across the whole boot. Each row averages two boots.
Within each comparison we ran the windows in table order and then
in reverse. The reset trial restored 64 KiB at readiness in both
arms. The initial setting remained in effect in the other trials.

| Hints | Window, KiB | Guest Cached, MiB | VMM physical, MiB | VMM CPU seconds |
| --- | ---: | ---: | ---: | ---: |
| Twice | 64 | 128.64 | 323.26 | 4.410 |
| Twice | 16 | 101.35 | 298.49 | 4.661 |
| Twice with reset | 64 | 128.26 | 329.77 | 4.447 |
| Twice with reset | 16 | 101.45 | 298.34 | 4.668 |
| After requests | 64 | 127.47 | 330.82 | 4.391 |
| After requests | 16 | 101.15 | 331.59 | 4.374 |
| After requests | 32 | 114.70 | 330.11 | 4.380 |

At 16 KiB the guest consistently cached less data. The VMM saved
memory only in the two comparisons that also cost more CPU. Timing
and the number of cache hints changed together, so these results
cannot isolate their effects. We kept the kernel default.

### Snapshotter metadata serialization

Containerd v2.2.3 polls snapshot statistics every ten seconds. Its
metadata walk calls Stat on the backing snapshotter for each entry.
Stat and Update return just one protobuf field. Encoding that field
directly avoids traversing the serialized reply again to append an
empty list. This preserves the polling interval and the lookup of
current state. `tests/snapshot_route.bend` compares the bytes with the
generic encoder for empty fields, UTF-8 labels and a multibyte length.

On macOS ARM64 we compiled both versions with Bend 2.0.40 and
`clang -Oz`. Each process used one Bend worker and summed the lengths
of 5,000 active snapshot replies with a numbered name and a SHA-256
chain as both parent and label value. Both totals were 933,766 bytes.
Over twelve pairs in alternating order, median process CPU time fell
from 47.84 ms to 42.34 ms. The benchmark excludes gRPC, filesystem
access and the VM. It gives no estimate of whole-cluster CPU savings.

### Second full awake interval on a staged ARM64 release

On 2026-12-16 we repeated the [earlier awake test](#full-awake-interval-with-idle-queue-timers-stopped)
with the node disk from `85882bc` and the other guest inputs from
`v1.36.6-ba29f69f`. The signed Darwin ARM64 binary for the local
`v1.36.6-79e29ef3` release had SHA-256
`39f0165b070d1abf67dd830f29ba1ae5d9adb8adf2aa41799aee6d1ed2861e91`.
It predates the snapshotter change in `c088374`. We used an isolated
home, a local archive mirror and bare `vk8s create one` with automatic
sleep enabled. The installed kernel, node image and CoreDNS layer
matched the build outputs byte for byte.

After rollout and two minutes of settling, the same four host processes
stayed up for 601 seconds. Their combined CPU time rose from 15.46 to
28.12 seconds. The final disk sample includes 80,100 KiB for the home
and 4,832 KiB for the executable. Both journal checkpoints completed.

| Metric | Staged sample | Reduction from 75863d7 | Release threshold |
| --- | ---: | ---: | ---: |
| Physical memory at end, MiB | 637.67 | 51.6% | 461.475 |
| CPU, % of one core | 2.1065 | 76.0% | 1.313925 |
| Allocated disk at end, MiB | 82.94 | 81.1% | 65.871 |

Minute samples ranged from 613.50 to 637.67 MiB physical memory
and 82.86 to 84.12 MiB allocated disk. Compared with the earlier
staged run, end memory rose by 8.56 MiB and CPU time by 0.04 seconds.
One boot per build cannot isolate the effect of the node changes.
Neither run measures the published release.

CoreDNS and kube-proxy had zero restarts. Readiness, PodSpec lookup
with `kubectl explain`, a ConfigMap write and read, and a Deployment
scaled from one to two ready pods with distinct IPs all passed.
Cleanup left no test processes.

### ARM64 default launch with the updated kernel and kubelet, 2026-12-16

We staged `v1.36.6-821b581e` from `5bb7a0b` using the previous guest
inputs with the new node disk and repacked kernel. The signed Darwin
ARM64 executable had SHA-256
`d80b15b4403d5c89ca4d0b8752269ea82c423c6d83475a199d14292f9e0633a4`.
We verified the signature and all 14 release checksums. A fresh
isolated home used a private mirror of the unpublished archives.
Bare `vk8s create one` selected two vCPUs, 2,048 MiB, one Go execution
slot, managed single-node networking and a 900-second idle timeout.
The installed kernel, node image and CoreDNS layer matched the inputs
byte for byte. The VM stayed awake.

We subsequently found that the reused base image came from a cached
Debian tar built before `77226e3`. Rebuilding with the current
`scripts/guest/debs.py` and pinned packages removed 15 tools and links,
reducing the Alpine base by 462,848 bytes and the initramfs by 2,560
bytes. The results below describe the original staged files. We have
not subtracted the file size changes from the measured allocation.

After system rollout and two minutes of settling, the same four host
processes used 12.40 CPU seconds over 601 seconds. We summed their
`ps` times (16.28 to 28.68 seconds) and macOS physical footprints
via `proc_pid_rusage`. Minute samples in the window ranged from
603.19 to 627.78 MiB of memory and 82.79 to 84.03 MiB of allocated
disk. The final disk sample includes the home (80,020 KiB) and
executable (4,832 KiB).

| Metric | Staged sample | Reduction from 75863d7 | Additional cut for release |
| --- | ---: | ---: | ---: |
| Physical memory at end, MiB | 627.78 | 52.4% | 166.31 |
| CPU, % of one core | 2.0632 | 76.4% | 0.7493 percentage points |
| Allocated disk at end, MiB | 82.86 | 81.1% | 16.99 |

Both journal checkpoints completed. CoreDNS and kube-proxy reported
zero restarts. Readiness, PodSpec lookup, a ConfigMap write and read,
and a Deployment scaling from one to two ready pods with distinct
addresses passed after the idle window. Cleanup left no test processes.
One run cannot attribute changes to individual optimizations. This
sample remains separate from the published release results.

#### Where the disk space went

We measured the installed files with `du -sk` during settling. The
first nine rows total 76,048 KiB (74.27 MiB). Even without writable
state or other cached files, these exceed the 65.871 MiB release
threshold by 8.39 MiB.

| Component | Allocated KiB |
| --- | ---: |
| Node disk | 34,628 |
| Main CoreDNS layer | 11,364 |
| Base disk | 9,028 |
| Kernel | 7,340 |
| Control-plane disk | 5,248 |
| Host executable | 4,832 |
| Host TLS libraries | 2,784 |
| Initramfs | 808 |
| Compressed data template | 16 |
| Writable disk at end | 7,356 |
| Remaining files at end, by subtraction | 1,448 |

We summed the XZ streams for each regular file on the node disk
and checked the decompressed bytes against the build inputs by
SHA-256. The shared Kubernetes executable accounted for 20,737,236
bytes, containerd and ctr for 8,719,992, runc for 2,757,592, the
shim for 1,956,684, the CNI plugins for 1,095,260 and the pause
archive for 190,012. The remaining 2,296 bytes include filesystem
metadata, the CNI marker and padding. The shared Kubernetes binary
and the main CoreDNS layer together occupy over 30 MiB, so reducing
duplication between those builds is worth testing against the
[earlier CoreDNS experiment](kube-multicall.md#coredns-sharing-experiment-on-arm64).

## Hadron ARM64 kernel experiment, 2026-12-16

We tested the generic Hadron kernel with the vk8s userspace. The
[cloud configuration](https://github.com/kairos-io/hadron/blob/63f7b6fc37b8565fb4c88c3d66634e2e8919c711/files/kernel/cloud-arm64.config)
disables 9P and virtio-vsock. The generic build includes both as
modules. We used the first layer of the Linux ARM64
[Hadron v0.6.3 Core v4.9.3 image](https://quay.io/repository/kairos/hadron?tab=tags&tag=v0.6.3-core-arm64-generic-v4.9.3),
with these SHA-256 values.

| Input | SHA-256 |
| --- | --- |
| ARM64 manifest | `07c7e3f9fbf58b0d88ef89099d3ccfb56b0e0826af7b109e30e4871420f7bcc3` |
| First layer | `6e4ec265d66f034709cf9f85715a8924e9d8d9ed1be64721de9e5d798f4162cc` |
| Raw boot/vmlinuz-7.3.0-hadron | `3de3693313ac1291f1f531b99d083fe54a24b9a7fba3aa4b5c3db83279fd0442` |

We compressed the raw image with the same XZ settings as Alpine
(`xz -T1 --check=crc32 --lzma2=dict=2MiB,lc=2,lp=2`). We resolved
both module lists against the matching `usr/lib/modules/7.3.0-hadron`,
decompressed the selected `.ko.zst` files and removed the `.zst`
suffixes in the scratch copy of `modules.dep`. The kernel's embedded
config confirms `CONFIG_NETFILTER_NETLINK=y`, so we listed nfnetlink
as built in for the resolver. We ran `scripts/guest/pack.sh` with
the same vk8s binary, Debian files, CA bundle, BusyBox and base XZ
settings for both kernels. The Alpine outputs matched the staged
`v1.36.6-821b581e` initramfs and base disk byte for byte.

| File length in bytes | Alpine 6.18.65-0-virt | Hadron 7.3.0 |
| --- | ---: | ---: |
| XZ kernel | 7,513,216 | 14,746,004 |
| Initramfs | 1,359,872 | 1,170,432 |
| Base disk | 9,244,672 | 8,499,200 |
| Total | 18,117,760 | 24,415,636 |

The initramfs and base disk carried 3 early and 80 late modules for
Alpine, 1 early and 68 late for Hadron. The smaller module set offset
only part of the kernel increase. File lengths exclude filesystem
allocation effects such as sparse extents.

Run `scripts/bench/guest-kernel.sh VK8S KERNEL VK8S.CPIO BASE.IMG NODE.IMG`
once per sample with a signed macOS ARM64 host. Use the same node disk
and pair each kernel with its own initramfs and base disk. Each boot
used one vCPU, 256 MiB and order 2 free-page reporting. The temporary
PID 1 loaded the modules, mounted both read-only SquashFS disks and
cgroup v2, and read a file over virtio-9P. It sampled guest memory
before running `iptables -V` and `kubelet --version`. We sampled
macOS VMM physical footprint nine seconds after those commands exited.
CPU seconds include the entire boot, eleven seconds waiting and poweroff.

| Boot order | Guest MemAvailable, KiB | VMM physical, KiB | VMM CPU seconds |
| --- | ---: | ---: | ---: |
| Alpine | 188,452 | 214,656 | 1.854 |
| Hadron | 150,492 | 241,072 | 2.355 |
| Hadron | 150,488 | 240,496 | 2.373 |
| Alpine | 188,360 | 214,624 | 1.854 |

Hadron added 6.01 MiB to the three files and averaged 25.53 MiB
more host physical memory and 0.51 more CPU seconds per boot. We kept
Alpine. These numbers cover a kernel and module swap with a short
startup workload. They do not measure a full Hadron OS, a Kairos
installation, or an idle Kubernetes cluster.

### Hadron Cloud configuration

The ARM64 `ghcr.io/kairos-io/hadron-cloud:v0.6.3` kernel has a
17,852,928-byte raw image and compresses to 5,420,752 bytes using
the same settings. Its embedded config lacks the PL011 console,
PL031 clock, 9P, virtio-vsock and several netfilter options. This
smaller file cannot substitute for either kernel in the table.

The experimental [configuration fragment](../../scripts/guest/hadron-arm64.config)
starts with [Hadron's ARM64 Cloud configuration](https://github.com/kairos-io/hadron/blob/v0.6.3/files/kernel/cloud-arm64.config).
Use a clean Linux 7.3 source tree and an empty output directory.
[Hadron v0.6.3](https://github.com/kairos-io/hadron/blob/v0.6.3/sources.yaml)
pins the source archive to SHA-256
`87363c24f10e06321eb362765521094e94471f6bff8bce2d6b3e40f39f004953`.

```sh
fragment=$PWD/scripts/guest/hadron-arm64.config
mkdir -p "$OUT"
curl -fLsS https://raw.githubusercontent.com/kairos-io/hadron/v0.6.3/files/kernel/cloud-arm64.config -o "$OUT/cloud"
echo "68f7bb05781caaa474ffe2b0ca4d95935cfe425f8668e0a8cee0dbf62a19db49  $OUT/cloud" | shasum -a 256 -c -
cat "$OUT/cloud" "$fragment" > "$OUT/.config"
make -C "$LINUX" O="$OUT" ARCH=arm64 LLVM=1 olddefconfig
grep -qx 'CONFIG_NR_CPUS=64' "$OUT/.config"
```

The measurements below used the fragment at `9a49624`, which inherited
Hadron Cloud's two-CPU ceiling. The current fragment allows the full
1–64 vCPU range accepted by bend-vmm. This is a build-time maximum.
Plain create still requests two vCPUs. Comparing Linux 7.3
`olddefconfig` outputs also showed three automatically enabled settings,
`SPLIT_PTE_PTLOCKS`, `SPLIT_PMD_PTLOCKS` and
`HUGETLB_PMD_PAGE_TABLE_SHARING`. No other settings changed.
Rebuild and remeasure before
publishing, and verify that a node created with four vCPUs reports four
in `.status.capacity.cpu`.

The fragment removes PCI, ACPI, EFI and nested virtualization from
the device-tree guest. It restores the drivers above, keeps 4 KiB
pages and requests stack and user-copy checks. We verified the
resolved settings with Clang 22.1.8. For a Linux build with LLVM,
OpenSSL, kmod and the kernel build dependencies installed, continue
with the same absolute paths and an empty staging directory.

```sh
make -C "$LINUX" O="$OUT" ARCH=arm64 LLVM=1 -j1 Image modules
make -C "$LINUX" O="$OUT" ARCH=arm64 LLVM=1 -j1 INSTALL_MOD_STRIP=1 \
  INSTALL_MOD_PATH="$STAGE" modules_install
release=$(cat "$OUT/include/config/kernel.release")
install -Dm644 "$OUT/.config" "$STAGE/boot/config-$release"
depmod -b "$STAGE" "$release"
xz -T1 --check=crc32 --lzma2=dict=2MiB,lc=2,lp=2 -c \
  "$OUT/arch/arm64/boot/Image" >"$STAGE/Image"
xz -dc "$STAGE/Image" | cmp - "$OUT/arch/arm64/boot/Image"
```

Pass `$STAGE` as the kernel root to `scripts/guest/pack.sh`. The resolver
recognizes built-in nfnetlink from `CONFIG_NETFILTER_NETLINK=y` in the
matching config when Linux omits it from `modules.builtin`. Keep that
file unmodified. Use `$STAGE/Image` in the staged release directory.
The release packer marks precompressed XZ kernels as requiring a host
with a direct XZ decoder.

The measured build ran on macOS with a
case-sensitive scratch volume, GNU Make 4.4.1, GNU sed, Bison 3.8.2
and LLVM 22.1.8. Local host-tool adaptations provided ELF and byte
order headers, avoided a Darwin UUID type conflict and used the cpio
writer's read/write fallback. We derived module dependencies from the
signed modules' ELF metadata because macOS lacks depmod. The kernel
used a build-local signing key. These files are experimental and
their hashes will vary with the key.

### Three kernels with the current guest tools

We regenerated the Debian tar from pinned packages for all three
builds. All other userspace inputs and the node disk stayed fixed.
The customized kernel had the early drivers built in and loaded
69 modules from the base image. Its raw image was 13,258,760 bytes.

| File length in bytes | Alpine | Hadron generic | Customized Cloud |
| --- | ---: | ---: | ---: |
| XZ kernel | 7,513,216 | 14,746,004 | 4,209,780 |
| Initramfs | 1,357,312 | 1,167,872 | 1,139,200 |
| Base disk | 8,781,824 | 8,036,352 | 7,811,072 |
| Total | 17,652,352 | 23,950,228 | 13,160,052 |

All six boots passed `scripts/bench/guest-kernel.sh` with the same
signed host and Kubernetes v1.36.6 node image as above.

| Boot order | Guest MemAvailable, KiB | VMM physical, KiB | VMM CPU seconds |
| --- | ---: | ---: | ---: |
| Customized Cloud | 218,012 | 181,392 | 1.672 |
| Alpine | 188,404 | 213,632 | 1.832 |
| Hadron generic | 150,368 | 244,144 | 2.353 |
| Hadron generic | 150,400 | 242,944 | 2.327 |
| Alpine | 188,388 | 214,864 | 1.837 |
| Customized Cloud | 218,424 | 181,024 | 1.641 |

Compared with Alpine, the customized kernel saved 4.28 MiB in file
lengths and averaged 32.27 MiB less host physical memory and 0.18
fewer CPU seconds per boot. The comparison changes kernel version,
compiler, configuration and module set together.

### Customized Cloud under API traffic

We ran the [API traffic workload](#mapping-windows-with-api-traffic)
with each kernel in a 512 MiB, one-vCPU VM. Both used the default
fault window, order 2 free-page reporting and both executable cache
hints. Each VM ran Kine over a local Unix socket and kube-apiserver
on loopback. We loaded the normal early and late module lists before
generating temporary TLS credentials.

This last detail mattered. A preliminary probe loaded only the balloon
driver after mounting the disks. It omitted virtio-rng and measured
7.66 CPU seconds per boot on Customized Cloud versus 4.35 on Alpine.
A timed follow-up spent 3.74 seconds of guest uptime generating
credentials on Customized Cloud. With the full list this step took
0.12 seconds on the first repeat. Loading all modules together prevents
attributing the difference to one driver.

All four full-list runs passed readiness, 100 authenticated namespace
lists, PodSpec lookup in OpenAPI v2 and core v1 OpenAPI v3, and final
readiness. Both memory columns show VMM physical footprint nine
seconds after the corresponding cache hint.

| Boot order | Ready, KiB | After API traffic, KiB | 100 lists, ms | VMM CPU seconds |
| --- | ---: | ---: | ---: | ---: |
| Customized Cloud | 282,145 | 309,761 | 43.02 | 3.049 |
| Alpine | 321,617 | 348,833 | 29.73 | 3.356 |
| Alpine | 321,649 | 354,161 | 45.76 | 3.333 |
| Customized Cloud | 280,529 | 316,161 | 56.02 | 2.990 |

Customized Cloud averaged 37.63 MiB less host memory after the requests
and 0.33 fewer CPU seconds across the entire boot. The list batches
averaged 49.52 ms versus 37.74 ms on Alpine. The ranges overlap and
two samples each cannot establish a latency regression. These probes
omit the node services, controller manager, scheduler, system pods,
persistent disk and user workloads. The production default remains
Alpine pending full-cluster validation and a reproducible release build.

### First full cluster boot with the customized kernel

On macOS ARM64 we staged the unpublished guest `v1.36.6-a092f624`.
The ad hoc signed Darwin executable had SHA-256
`fa3b57bedce2211f2b5298f363e9891200cc6b14e6e9992102a4e5f966b80de1`.
All 14 release checksums passed. A fresh isolated home and private
download mirror kept the installed clusters separate. We used
`vk8s create one` with the default two vCPUs, 2,048 MiB, one Go
execution slot, free-page reporting and managed pod networking.

The node reported `7.3.0-vk8s-hadron`. The API was ready and CoreDNS
and kube-proxy rolled out. The VM attached the expected three
read-only disks. The installed kernel, initramfs, base disk, node
disk and CoreDNS layer matched the staged files byte for byte.
Repacking with the matching kernel config and the original built-in
module list also reproduced the initramfs and base disk exactly.

| Allocated space, KiB | Earlier staged Alpine | Customized Cloud |
| --- | ---: | ---: |
| Kernel | 7,340 | 4,112 |
| Base disk | 9,028 | 7,628 |
| Initramfs | 808 | 732 |
| All three | 17,176 | 12,472 |

The difference of 4,704 KiB includes the refreshed Debian files
described above. The guest assets, main DNS layer and executable
alone occupied 55,148 + 11,364 + 4,832 KiB, or 69.67 MiB. That
exceeds the release disk target by 3.80 MiB before writable state.

The host safety guard ended the first attempt after minute eight
when free memory fell below the reserve. The four processes together
used 598.95 MiB of physical memory at that sample. Allocated space
including the executable was 79.43 MiB. Cleanup removed the test
cluster and all four processes. We exclude this interrupted sample
from the ten-minute comparison.

### Shared CoreDNS and the customized kernel, 2026-12-17

A fresh isolated home installed the staged `v1.36.6-08a43e29` archives
from a private mirror. We used the normal `vk8s create one` command.
The VM ran `7.3.0-vk8s-hadron` with two vCPUs, 2,048 MiB, free-page
reporting, one Go execution slot and managed single-node networking.
We checked the release archive hashes, the host signature and the
attached kernel and guest images. The ad hoc signed Darwin ARM64
executable had SHA-256
`ebcf7c4f454f31f78d828b9c4e1ade4256c9f8463167f6e125e25d73802af5c2`.

We staged the [stock Go shared CoreDNS build](kube-multicall.md#coredns-watching-the-kubernetes-api-on-arm64)
with the version marker on the node disk. The node image had SHA-256
`9690e0cb9f332ff9d17232ce9979e6aa1f28ad9c3eda700f172b216ba075028b`.
It occupied 37,880 KiB, up 3,252 KiB. CoreDNS ran as `/coredns` in
the existing pause image with pull policy Never. We confirmed the
11,364 KiB DNS layer was absent both before and after the idle window.
The two changes together saved 8,112 KiB. Published pins remain unchanged.

After rollout and two minutes of settling, the same four host processes
used 8.76 CPU seconds over 601 awake seconds. At the end, their physical
footprints totaled 559,665 KiB. The isolated home occupied 65,924 KiB,
including 7,308 KiB of writable disk. The executable added 4,832 KiB.

| Metric | Staged result | Reduction from 75863d7 mean | Above release threshold |
| --- | ---: | ---: | ---: |
| Physical memory at end, MiB | 546.55 | 58.5% | 85.07 |
| CPU, % of one core | 1.4576 | 83.4% | 0.1436 percentage points |
| Allocated disk at end, MiB | 69.10 | 84.3% | 3.23 |

Both journal checkpoints completed. CoreDNS and kube-proxy stayed
ready with zero restarts. After the window, API readiness, PodSpec
lookup, ConfigMap creation and readback, scaling a Deployment to two
ready pods with distinct addresses, and resolving a new Service from
a pod all passed. Cleanup left no test processes. This is one run
with several changes since the previous complete trial. The results
do not establish the contribution of any one change to CPU or memory.

#### Sparse disk cache on macOS

We extracted the staged 16 GiB template on APFS. It had 606,208 bytes
allocated across 20 extents. A read-only mapping with no page accesses
and a mincore scan found 1,046 MiB resident after one second. The
`BinFile.drop_holes` effect walked the first 2 GiB with SEEK_HOLE and
SEEK_DATA and called msync with MS_SYNC and MS_INVALIDATE on whole pages
inside holes. The next scan found less than 1 MiB resident in each
GiB. The logical size, allocated size, extent boundaries and SHA-256
of every data extent were unchanged. The effect ran in a separate
test process and took 202 ms including process startup.

The CLI requests this once after creation and when a worker joins.
A scan of the live data disk at rollout, before the settling interval,
found about 8 MiB cached. The cache is reclaimable host memory and
is separate from process physical footprint. We do not add these
savings to the table. Run `tests/bin_file.sh` on macOS for the small
sparse file, symlink and directory checks.

### Which guest pages stayed in use after rollout

We booted the staged ARM64 release above in a new isolated home. After
rollout and 135 seconds of settling, we created one temporary hostPID
observer pod from the local pause image with BusyBox mounted read-only.
The pod changes memory use, so these numbers are diagnostic. We read
`/proc/meminfo`, `/proc/vmstat` and `smaps`, wrote 3 to `clear_refs` for the
system commands and read the counters again after 90 seconds.

| Guest counter, KiB | Start | End |
| --- | ---: | ---: |
| AnonPages | 262,308 | 260,980 |
| Cached | 191,652 | 193,320 |
| Mapped | 146,452 | 146,780 |
| Slab | 19,672 | 19,784 |

The API server and the controller manager with scheduler used 77,936
and 45,020 KiB of anonymous PSS at the end. Kubelet used 26,840 KiB,
containerd 22,584 KiB and Kine 13,352 KiB. Kube-router, CoreDNS and
kube-proxy together used 56,804 KiB. The guest reported zero additional
file refaults and zero new proactive scans during the interval.

For private `r-xp` and `r--p` executable mappings over 512 KiB resident,
we grouped paths by the underlying command build. The shared executable
appears as kubelet, kube-proxy and coredns in different mount namespaces.

| Executable | End PSS, KiB | Summed Referenced, KiB |
| --- | ---: | ---: |
| Shared Kubernetes and DNS, six processes | 94,743 | 45,300 |
| containerd | 28,972 | 8,424 |
| Kine | 12,502 | 4,044 |
| containerd shim, three processes including observer | 6,920 | 6,940 |

PSS divides the cost of shared pages among their mappings. Referenced
counts each mapping separately and can count the same page several
times. Neither column predicts how much the host would recover after
eviction. A subsequent access can also bring adjacent pages back.

### Smaller mappings during the first reclaim pass

Two more boots used the same staged assets and created the observer
immediately after rollout. In its private mount namespace the observer
mounted debugfs, confirmed `fault_around_bytes` was 65,536, wrote 4,096,
checked the value and unmounted debugfs. The change applies guest-wide.
Both writes preceded the normal first file reclaim. After 135 seconds
of settling, Cached was 168,428 and 166,612 KiB, and Mapped was
93,232 and 93,832 KiB. Mapping less data left more unmapped cache.
The first observer expired before its second measurement and we discarded
that boot from the comparison below.

We compared the second boot with one more using the original 65,536
bytes throughout. In each, after the initial sample and `clear_refs`, we
waited 90 seconds and collected the counters again. We then requested
one additional 72 MiB of file reclaim from the root cgroup with
`72M swappiness=0`. This manual request bypassed the normal refault
backoff in the disposable guest. The table uses the summed physical
footprint of all four vk8s processes nearest the logged whole second
just before the request and 30 seconds later.

| Window | Cached / Mapped at first sample, KiB | Cached before / just after request, KiB | Host before / 30 seconds later, MiB |
| --- | ---: | ---: | ---: |
| 4 KiB | 166,612 / 93,832 | 177,268 / 103,632 | 563.97 / 545.86 |
| 64 KiB | 171,120 / 140,528 | 176,164 / 102,572 | 556.89 / 526.06 |

The smaller window reduced Mapped by 45.6 MiB at the first sample
but reduced Cached by only 4.4 MiB. The VMM used 24.07 CPU seconds
over 109 seconds between the first two samples with the smaller
window and 2.43 over 91 seconds with the default. These intervals
include the observer and remote exec. Timing varied and the single
pair cannot isolate the cause of the extra CPU time.

After 62 seconds the 4 KiB run had already refilled 41.4 MiB of
cache and recorded another 5,959 file refaults in `/proc/vmstat`,
above the normal backoff threshold of 2,560. API readiness, PodSpec
help, ConfigMap creation and readback passed. The host load guard
stopped the 64 KiB run about 33 seconds after the request, so there
is no matching longer sample. We kept the normal window and backoff.

### Restoring the default mapping window at readiness

We tested the smaller window during startup alone. Six 512 MiB
one-vCPU VM boots used the kernel and assets of the staged
`v1.36.6-08a43e29` build, the normal early and late modules and
`unix:///var/lib/vcluster/kine.sock` so that the API server could
share the local Kine connection. We set the window before launching
Kine and the API server, restored 64 KiB at API readiness and read
the setting back. Each run then listed namespaces 100 times and
looked up PodSpec in OpenAPI v2 and core v1 v3. All six passed.

As in the earlier [API traffic test](#mapping-windows-with-api-traffic),
we advised away unused executable pages at readiness and again after
the requests, sampling the VMM nine seconds after each hint. These
are means of two runs in the order 64, 16, 4, 4, 16, 64 KiB.

| Startup window | Ready, MiB | After traffic, MiB | 100 lists, ms | Boot CPU seconds |
| --- | ---: | ---: | ---: | ---: |
| 64 KiB | 291.55 | 309.05 | 34.28 | 3.324 |
| 16 KiB | 276.36 | 280.06 | 66.61 | 3.532 |
| 4 KiB | 268.13 | 258.62 | 585.93 | 7.125 |

For the full cluster we staged a private PID 1 that selected 16 KiB
during managed node startup and restored 64 KiB when the boot plan
finished. The experimental build `v1.36.6-8cb12d39` used the same
two-vCPU kernel and role disks except for the rebuilt base image.
We used plain `vk8s create one`, a fresh isolated home and a local
mirror of the unpublished archives. No tuning flags were supplied.
PID 1 reported restoration at 14.4 seconds of guest uptime. After
sampling, an independent pod read back 65,536 bytes.

| Staged build | End physical MiB | CPU seconds / awake seconds | CPU, one core | Allocated MiB |
| --- | ---: | ---: | ---: | ---: |
| Original window, 08a43e29 | 546.55 | 8.76 / 601 | 1.4576% | 69.10 |
| Smaller during startup, 8cb12d39 | 554.17 | 10.10 / 601 | 1.6805% | 69.14 |

Both checkpoints completed. API readiness, PodSpec help, ConfigMap
creation and readback, scaling a Deployment to two pods and resolving
a Service passed. CoreDNS and kube-proxy had zero restarts. One pair
cannot isolate boot variation. The full run gave no evidence of the
memory saving seen in the smaller test. We discarded the PID 1 change.

### Smaller SQLite write-ahead log on arm64

We staged v1.36.6-49d6b671 with the same components as 08a43e29 except
for the control-plane image. Both Kine builds now ask SQLite to checkpoint
after 128 pages instead of 1,000 and retain at most 640 KiB when reusing
the log. This is a reuse limit. Large transactions or a reader holding
an old snapshot can still grow the file. The SQLite test checks both
cases and reads back the data after reuse. Page size and synchronous
mode stayed the same.

| Staged default | End physical MiB | CPU seconds / awake seconds | CPU, one core | Allocated MiB |
| --- | ---: | ---: | ---: | ---: |
| 08a43e29 | 546.55 | 8.76 / 601 | 1.4576% | 69.10 |
| 49d6b671 | 546.88 | 9.14 / 600 | 1.5233% | 65.91 |

The isolated default create used a local mirror and the earlier
two-CPU Hadron kernel. After two minutes to settle and ten minutes
awake, assets and cluster state occupied 67,492 KiB, about 40 KiB over
the interim disk target. Allocation varied during the sample. The log
ended at 655,360 bytes versus 4,148,872 in a separate inspection of the
earlier build. Both journal checkpoints passed. API readiness, PodSpec
help, ConfigMap readback, scaling to two pods and Service DNS passed
with zero CoreDNS or kube-proxy restarts. One run per build provides
no evidence of a CPU or memory improvement.

More frequent checkpoints cost write throughput. In a native macOS
arm64 single-connection test with automatic checkpoints enabled,
2,000 revision writes took 155 and 143 ms with the old defaults and
207 and 199 ms with the new ones (old, new, new, old). Mean time per
write rose about 36.5%, from 74.4 to 101.6 microseconds. Measure
write-heavy workloads through the guest API before release.

### ARM64 base disk with 1 MiB XZ blocks

On ARM64 with matching kernel and packer support, the base disk now
uses the same 1 MiB XZ blocks as the roles. AMD64 keeps its 256 KiB XZ
base. The Zstd fallback is unchanged. The 32,612 KiB guest root packed
into 7,268 KiB instead of 7,632 KiB. An explicit build and the default
build produced identical images. The unpacked initramfs matched
49d6b671 byte for byte even though the tar member timestamp changed.
Keeping raw newc also preserves direct extraction with GNU cpio on
native Linux and in the node host.

We staged v1.36.6-cb345cf2 with the same two-CPU Hadron kernel and
Kubernetes build as 49d6b671. An isolated macOS ARM64 home used a
local mirror of the unpublished release archives and plain
`vk8s create one`. Four host processes stayed up through two minutes
of settling and ten minutes awake.

| Staged default | End physical MiB | CPU seconds / awake seconds | CPU, one core | Allocated MiB |
| --- | ---: | ---: | ---: | ---: |
| 49d6b671 | 546.88 | 9.14 / 600 | 1.5233% | 65.91 |
| cb345cf2 | 546.86 | 8.87 / 600 | 1.4783% | 65.58 |

The home occupied 62,324 KiB and the executable 4,832 KiB. The data
disk ended 32 KiB larger than before, leaving a net saving of 336 KiB.
The endpoint was 85.07% below the 439.14 MiB baseline. Minute samples
during the awake interval ranged from 65.32 to 66.03 MiB as writes
accumulated and the second journal checkpoint freed space. The first
minute after rollout reached 71.27 MiB. A single endpoint below the
65.871 MiB release threshold leaves little margin for variation.

Both journal checkpoints completed. API readiness, PodSpec help,
ConfigMap write and readback, scaling a Deployment to two pods and
resolving a Service from a pod passed. CoreDNS and kube-proxy had zero
restarts. Repeat with the release kernel before drawing conclusions
about CPU, RAM or the release threshold.

### Executable residency during the first file reclaim

Three diagnostic boots used the same staged cb345cf2 release. A
temporary privileged observer ran in a fresh disposable guest after
rollout. It checked the guest fault window through debugfs and used
`mincore` on read-only executables without reading the file data.
One guest kept 64 KiB throughout. Another used 4 KiB from about
20 seconds of uptime. A third changed to 4 KiB at 20 seconds and
restored 64 KiB at 98 seconds, after the first reclaim and before
PID 1's executable hints. All three passed API readiness, PodSpec
help and ConfigMap readback. The observer changes memory and CPU,
so these figures do not qualify as default release measurements.

| Window | Kubernetes executable before PID 1 hints, KiB | After, KiB | Host MiB after | Host MiB about 50 s later | CPU seconds in that interval |
| --- | ---: | ---: | ---: | ---: | ---: |
| 64 KiB | 123,952 | 91,700 | 560.74 | 558.63 | 1.21 / 50 |
| 4 KiB | 119,940 | 69,036 | 536.08 | 538.47 | 8.35 / 52 |
| 4 then 64 KiB | 120,964 | 79,996 | 549.30 | 550.08 | 5.52 / 51 |

At the last sample shown we asked for another POSIX_FADV_DONTNEED
pass. It removed 1,292, 21,332 and 13,400 KiB respectively from the
shared executable. The next remote exec itself brought back the
11,232 KiB runc file in all three guests. In the restored case the
shared executable went from 78,224 KiB immediately after the hint to
92,132 KiB after 110 seconds. Following the API checks and 55 more
seconds it occupied 97,032 KiB and the host footprint was 562.16 MiB.
We kept the kernel window and the single cleanup pass. The reduced
window raised CPU cost even when restored before the file hints.

### Reproducing the shared DNS role disks from the guest builder

We ran the versioned ARM64 builder for v1.36.6 with the six Kubernetes
inputs, Go 1.26.10 and each supported Zig version. The first run per
toolchain started without the corresponding executable in the role
cache. We reused local copies of the verified upstream archives,
a populated Go module cache and Go build objects. The second run
reused the verified executable without staging DNS sources. Both
paths created the node marker and control-plane links.

| Zig | SHA-256 of the node executable |
| --- | --- |
| 0.14.1 | `27190df3d9ee5daa7821e3637726580d34d7cce21eaf333abd4a34ffe13e8c9e` |
| 0.17.1 | `f3c6fbac3cf723577ff34c45ef9195f2a2aad2de73f2543be879fba7b88ef866` |

We then used `mksets.sh` with the full node and control-plane inputs,
the verified 0.17.1 cache, one compression worker and the normal
1 MiB XZ role format. Both outputs matched the staged cb345cf2 disks
byte for byte. The node digest was
`9690e0cb9f332ff9d17232ce9979e6aa1f28ad9c3eda700f172b216ba075028b`
and the control-plane digest was
`3a1ada49a55141a7f0059cbdb432fdfdbf1a3e48b7867948a03e8fc1aaaade48`.
This integrates the earlier DNS saving into the builder. Count it
once. The published assets have not changed. The worker transition
checks used simulated commands and still need a live release test.

### ARM64 release kernel with the higher CPU limit

The earlier cb345cf2 sample used a two-CPU kernel. We rebuilt Linux
7.3 from the same Hadron Cloud configuration and the vk8s fragment
with CONFIG_NR_CPUS=64. This raises the ceiling for explicit CPU
requests. The default node still requests two CPUs.

We used the macOS host-tool adaptations described above. The resolved
configuration matched the earlier olddefconfig check. We staged 198
signed modules, generated the checksum manifest and verified the
embedded configuration against the staged file. The direct XZ image
matched the command-line compressor's output byte for byte.

| Local build output | Bytes |
| --- | ---: |
| Raw ARM64 Image | 13,260,808 |
| Direct XZ Image | 4,214,992 |
| Initramfs | 1,139,200 |
| Base disk | 7,442,432 |

The initramfs matched cb345cf2 byte for byte. The base disk carried
69 late modules and stayed the same size. No early modules were
needed. The Linux release job builds with LLVM and runs depmod and
the QEMU role tests. This local build does not verify that job or
establish a new default cluster footprint.

The staged macOS release packer produced `v1.36.6-537c3da0`. We
checked the archives against SHA256SUMS, extracted Image.tgz and
compared it with the verified XZ output. The generated ARM64 manifest
requires direct XZ support and records the image digest
`d5fd1de5bf4c6f219c01f13ec7a5677923bc77612cb4e6fade56f3297c0e1f37`.
All role archives and the empty data disk archive matched cb345cf2.
The initramfs archive changed despite identical payload bytes.

We booted the new kernel and disks with the previous signed ARM64
host using `scripts/bench/guest-kernel.sh` with four vCPUs and 256 MiB.
Linux reported four processors and the probe loaded all 69 modules.
The read-only share, cgroup2, balloon reporting order, iptables and
kubelet version checks passed. The guest powered down with status zero.
This probe substitutes its own PID 1 and does not run a cluster.

### Hadron Cloud userspace compatibility

We listed the single ARM64 layer of `ghcr.io/kairos-io/hadron-cloud:v0.6.3`
(SHA-256 `cea6ae9dad0c85bd713fd819e53e8cdc6db72f951d315379496100ab0c4efa1e`).
It includes musl, OpenSSL 3, cpio, ip, conntrack, xtables-nft-multi and
the xtables set extension. Two differences matter for the guest.

* The staged vk8s-guest ELF requests `/lib/ld-linux-aarch64.so.1` and
  `libc.so.6`. The Cloud layer provides `ld-musl-aarch64.so.1` and
  `libc.so`. A musl trial needs a new PID 1 build and tests of the
  dynamically loaded TLS libraries.
* The Cloud layer includes kernel ipset modules but lacks the `ipset`
  command that kube-router uses. It also lacks the `bridge`, `tc` and
  `ss` commands retained by the Debian packer. Account for these
  differences and verify network policy before comparing disk sizes.

This inventory covers the published Cloud layer. The staged vk8s
kernel comparison kept the selected Debian files and Bend PID 1.

### ARM64 default cluster with the 64-CPU-capable kernel

We staged `v1.36.6-537c3da0` from the local build described above.
The ad hoc signed Darwin ARM64 host had SHA-256
`42768d4de4d13331d1b4f6df836e03aff3630a2b7c20e9eb4f3989db93a6629a`.
The mirror served unpublished archives from disk. A separate
`create one --cpus 4` reported four CPUs through the Kubernetes Node
API with kernel 7.3.0-vk8s-hadron. Readiness, PodSpec help and
ConfigMap write and readback passed on that node.

For the measurement we used a new isolated home and plain
`create one` with the default two CPUs and 2,048 MiB. We verified
the attached kernel, initramfs, base and role disks against the
staged files. Two earlier attempts ended at the host guard or disk
diagnostic and are excluded. After two minutes to settle, the same
four host processes used 8.65 CPU seconds in 601 awake seconds.

| Metric | Staged result | Reduction from 75863d7 mean |
| --- | ---: | ---: |
| Physical memory at end, MiB | 552.00 | 58.1% |
| CPU, % of one core | 1.4393 | 83.6% |
| Allocated disk at end, MiB | 65.57 | 85.07% |

The isolated home used 62,308 KiB, including 4,044 KiB for the
writable disk. The executable added 4,832 KiB. Including the
executable, disk usage varied from 65.33 to 66.03 MiB at minute
boundaries during the awake window and reached 70.83 MiB during
settling. Both journal checkpoints passed. CoreDNS ran from the
shared executable with no separate DNS layer. CoreDNS and kube-proxy
had zero restarts. After sampling we checked readiness, PodSpec
help, ConfigMap creation and readback, scaling from one to two
ready pods with distinct addresses and Service DNS from a test pod.
Cleanup left no test processes. This is a single local run and
does not establish a CPU or memory improvement over cb345cf2.

### ARM64 timer frequency comparison

We changed CONFIG_HZ_250 to CONFIG_HZ_100 in a private copy of the
resolved kernel configuration, set CONFIG_HZ to 100 and ran
olddefconfig. Those were the only differences in the resulting
configuration. Both kept tickless idle and disabled high-resolution
timers. We rebuilt the kernel, modules, archives and host as above.
The staged version was `v1.36.6-377fb624`, with Darwin ARM64 host
SHA-256 `30d979067ce5db556ab2cdda7080001c6a5cf56180420f10fcd63008ab198c94`.
All role archives and the empty data disk archive matched 537c3da0.

| Kernel timer | End memory, MiB | CPU seconds / awake seconds | CPU, % | End disk, MiB |
| --- | ---: | ---: | ---: | ---: |
| 250 Hz | 552.00 | 8.65 / 601 | 1.4393 | 65.57 |
| 100 Hz | 548.67 | 8.46 / 601 | 1.4077 | 65.55 |

The 100 Hz trial used the same plain create, checks and timing.
Both checkpoints passed and both system pods had zero restarts.
The end memory difference of 3.33 MiB is smaller than the variation
between the 250 Hz runs here and in the earlier two-CPU build.
One pair cannot establish a repeatable CPU saving of 0.19 seconds
or rule out a latency cost to short waits. We kept 250 Hz.

### Hadron Cloud musl comparison on ARM64

We built a private variant of 537c3da0 from the same 250 Hz kernel
and modules. The variant uses files from Hadron Cloud and six Alpine
packages. The kernel, Kubernetes version, Kine, control-plane archive,
data template, BusyBox, CA roots and optional role archives stayed
the same. Bend remained PID 1. We did not include systemd.

To reproduce the userspace tar, put the single linux/arm64 layer of
`ghcr.io/kairos-io/hadron-cloud:v0.6.3` in an input directory as
`cloud0.tgz`. Use the compressed blob whose digest is listed above.
Put the six APKs named in [the packer](https://github.com/chenhunghan/bend-vk8s/blob/2128240/scripts/bench/hadron-userspace.py)
beside it, from `https://dl-cdn.alpinelinux.org/alpine/v3.24/main/aarch64/`.
We checked the signed APK index and package data hashes and recorded
the SHA-256 of each input in the packer. With llvm-readelf on PATH, run

```sh
git show 2128240:scripts/bench/hadron-userspace.py > "$work/packer.py"
python3 "$work/packer.py" "$inputs" "$work/root.tar"
python3 tests/hadron_userspace.py
```

The measured root.tar digest is
`887e910938d4b460a109a711595f01948a6994af3132b9763fb66b519a312841`.
The packer follows the shared library dependencies of the binaries,
OpenSSL and xtables extensions. It takes ip, bridge, tc, ss, ipset
and libelf from Alpine. The Cloud image uses a BusyBox ip link
and lacks the other four networking commands. The cpio link uses
the existing initramfs BusyBox. This is a different tool selection
as well as a libc change.

| File length, bytes | Debian and glibc | Cloud and musl |
| --- | ---: | ---: |
| Userspace input tar | 26,337,280 | 17,817,600 |
| Bend guest executable | 4,293,872 | 4,292,856 |
| Base disk | 7,442,432 | 5,451,776 |
| Initramfs | 1,139,200 | 1,133,568 |
| Node disk | 38,789,120 | 38,793,216 |

The last three rows are separate boot files and together save
1,992,192 bytes. The base includes the first two rows. Do not add
them again. Both builds used XZ with 1 MiB blocks for the base and
node disks.

The tar alone cannot run the existing guest. In a separate build
tree we used Zig 0.17.1 with `-target aarch64-linux-musl -dynamic`
for the Bend guest and both cgo builds. For the Kubernetes and
containerd multicalls we retained Go 1.26.10's internal linker and
appended `-I /lib/ld-musl-aarch64.so.1` to the Go linker flags.
We changed the loader file mount to use `/assets/guest/usr/lib/libc.so`
at that path, mounted the guest library directory at `/usr/lib` and
adjusted the xtables probe. These changes apply both to the DNS and
proxy plans and to the kube-proxy manifest compiled into kubeadm.
The first trial missed the latter and failed its hostPath checks.

The musl libc in the layer lacks
`posix_spawn_file_actions_addclosefrom_np`. For this private run
we used Linux `close_range(3, ~0U, CLOSE_RANGE_CLOEXEC)` before
each spawn in both generated C paths. This changes descriptor flags
in the parent and cannot cover descriptors opened concurrently after
the call. Those private binaries must stay out of release manifests.
The measurements below predate the child isolation fix.

#### Full default cluster results

The musl variant was staged as `v1.36.6-483957d6`. The Darwin ARM64
binary had SHA-256
`df67b3a57e8f35dc8a472d2e0b36e2e569595aa1887bbb3e0377fc97b814ef1b`.
Compared with 537c3da0, only the initramfs, base and node archives
and the host that pins their digests changed. We ran plain
`vk8s create one` in a fresh isolated home using the staged file
mirror, two default CPUs, 2,048 MiB and the normal sleep setting.
Each row covers the same four host processes after two minutes to
settle and a further 601 seconds awake. Disk includes the host binary
and the isolated vk8s home. The host checks interrupted earlier
attempts, which we excluded.

| ARM64 userspace | End memory, MiB | CPU seconds | CPU, % of a core | End disk, MiB |
| --- | ---: | ---: | ---: | ---: |
| Debian, glibc | 552.00 | 8.65 | 1.4393 | 65.57 |
| Hadron Cloud with Alpine tools, musl | 542.74 | 8.71 | 1.4493 | 63.86 |

The musl run ended 9.26 MiB lower in memory and 1.71 MiB lower on
disk. Its writable disk used 4,244 KiB versus 4,044 KiB. CPU time
increased by 0.06 seconds. One run per variant on a shared Mac
cannot establish a repeatable CPU or memory improvement. At the
first sample after rollout musl used 684.75 MiB versus 673.61 MiB.
During the awake window the minute samples for musl ranged from
536.92 to 553.99 MiB and 63.66 to 64.35 MiB of disk.

The musl run completed both journal checkpoints. CoreDNS and
kube-proxy were ready with zero restarts. After the window, API
readiness, PodSpec help, ConfigMap creation and readback, scaling a
Deployment to two pods with distinct addresses, and Service DNS
from a pod passed. Two BusyBox pods ran with the normal image pull
path. The client reached the server over HTTP, failed twice after an
ingress deny policy and reached it again after policy deletion.
Cleanup left no trial processes. This single-node check does not
cover worker expansion, classic mode, upgrades or the release gates.

The Debian control separately passed `tests/isolation.sh` through
`scripts/isolated.sh` with the installed clusters running. Their
VMM PIDs stayed unchanged and their APIs still answered. Repeat
isolation on the final release build as required by
[the release procedure](../RELEASE.md#gates).

#### Follow-up on musl process launches

For a Linux musl guest, `scripts/compact-bend.py` now builds both
`Process.run` and the PID 1 service launcher with
`host/effs/guest_spawn.h`. The build checks the Bend runtime's file
actions against the reviewed 2.0.40 version before replacing them.
The glibc guest and Darwin host keep their native spawn paths.

After `_Fork`, the child sets up standard streams, reserves descriptor
3 for reporting errors and closes descriptors 4 and above using Linux
`close_range`. Successful exec closes descriptor 3. If setup or exec
fails, the parent gets the error code and reaps the child. This requires
a guest kernel with `close_range` and works before procfs is mounted.

In a two-vCPU, 256 MiB Hadron ARM64 VM, `tests/guest_spawn.c` passed
against the layer's dynamic musl. Two threads launched 16 commands and
16 services while opening descriptors. The test checked child descriptor
isolation, unchanged parent flags, pipe and log routing, PATH lookup,
service environment, sessions, signal handling, closed standard streams
and synchronous errors. Linux CI also builds the test with static musl.

The rebuilt private ARM64 set `v1.36.6-f5b31141` passed an isolated
`vk8s create one` with the normal defaults. The node, CoreDNS and
kube-proxy became ready. PodSpec help, ConfigMap readback, scaling
to two replicas, Service DNS from a pod, BusyBox image pulls and
HTTP before, during and after an ingress deny policy all behaved as
expected. Cleanup left no test processes. This was a functional run.
We did not repeat the 12-minute footprint window or change release pins.
