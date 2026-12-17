# Sharing Kubernetes executables by role

New ARM64 v1.36.6 guest builds use this layout by default. Existing
vk8s binaries still download the published role disks. The [live measurements](production-footprint.md)
use those downloads.

The ARM64 v1.36.6 shared Kubernetes binary, containerd and PID 1
use the musl loader from Hadron Cloud. The Go linker sets the loader
explicitly. CoreDNS and kube-proxy mount the same runtime read-only
from the base disk. Keep the loader, pod mounts and executable hashes
together when updating the guest. The standalone worker-only build
continues to target glibc.

## One executable for seven Kubernetes commands

When both role inputs are complete, ARM64 v1.36.6 builds with Zig
0.14.1 or 0.17.1 link the six installed Kubernetes commands,
kube-proxy, kube-router and CoreDNS 1.14.2 once. The
[DNS build](#generating-the-shared-coredns-entry-points-in-bend)
uses the stock Go runtime.
The node disk holds the executable as `kubelet` with relative links
for `kubeadm` and the stock `kube-router`. The
control-plane disk holds four relative links to `kubelet`. Standalone
and classic VMs mount both sets at the same path. Inspect the links
with both images extracted into one directory. A control-plane image
by itself has no executable at the other end of those links.

Dispatch still uses the invoked name. The API server and kubelet
retain their own processes. The controller manager and scheduler can
still share a process and restart together on wake. The shared build
uses the node's cgo settings, retains the complete kubectl CLI and
includes kubeadm's dry-run fake client. All linked packages initialize
in every process. Sharing clean code pages may save memory while
initializing extra packages can cost memory and startup time.

The earlier separate Linux ARM64 executables totaled 214,434,219 bytes.
The six-command executable was 147,587,337 bytes with each
supported Zig version. The versioned packer accepted both pinned
executables. After extracting the two images together, all six names
resolved to the expected bytes and the paired controller marker matched.
On macOS ARM64 a separate native build from the same adapted sources
passed help and version checks for all six commands with Go 1.26.10,
cgo and internal linking. This checks package initialization and
dispatch on Darwin. The Linux build has platform-specific dependencies.

We also replaced just the Kubernetes executables in the previous
local role disks using Zig 0.17.1 and repacked with 1 MiB XZ blocks.
This first comparison predates the OpenAPI v2 change below.

| Disk | Separate KiB | Shared KiB |
| --- | ---: | ---: |
| Node | 35,236 | 44,040 |
| Control plane | 27,868 | 8,496 |
| Both | 63,104 | 52,536 |

This saves 10.32 MiB (16.7%) across the two images. Workers using
the node image from a full release see an 8.60 MiB increase. A
worker-only build still produces the smaller node executable. The
standalone control-plane build retains its previous four entries.
The files above exclude the guest root, kernel, host, shared layers
and cluster state. See the [later ARM64 boot check](#openapi-route-callback-lifetime-on-arm64)
for the seven-command build.

## Kubelet lifecycle comparisons on ARM64

The [v1.36.6 pod lifecycle event generator](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/kubelet/pleg/generic.go#L336-L350)
polls the runtime and compares successive pod records. The shared ARM64
build checks whether the running and exited containers and sandboxes
have the same full IDs and states in the same order. If so, there are
no events to generate. The kubelet skips building a set of IDs and
looking each one up in both records. It still checks for a pending
reinspection. New or missing pods, reordered lists, changed states and
states other than running or exited follow the original algorithm.

The poll interval and CRI requests are unchanged. We considered
Kubernetes' alpha EventedPLEG. In [containerd v2.2.3](https://github.com/containerd/containerd/blob/77c84241c7cbdd9b4eca2591793e3d4f4317c590/internal/cri/server/helpers.go#L350-L369),
a failed sandbox lookup can produce an event with no sandbox status.
In an isolated Go test with the upstream fake runtime, we seeded the
cache with a running container and delivered a stop event without
sandbox status. [EventedPLEG](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/kubelet/pleg/evented.go#L220-L232)
discarded it and still reported healthy. After the global cache time
advanced, a newer-than query returned the old running state. In a
separate test, a regular relist observed the exit and emitted
`ContainerDied`. We kept polling.

`tests/kubelet/lifecycle_test.go` compares the generated events with
the upstream algorithm across 324 transitions. On macOS ARM64 with
Go 1.26.10, one execution slot and the release inlining settings,
one 250 ms benchmark per case measured the comparison below. Each
pod had one sandbox and unchanged running containers.

| Containers | Before, ns | After, ns | Bytes allocated before | After |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 235.9 | 9.8 | 280 | 0 |
| 8 | 1,060 | 32.2 | 960 | 0 |
| 32 | 5,710 | 126.3 | 4,480 | 0 |

These are costs per pod comparison. The benchmark excludes runtime
calls, changes to pod status and the rest of the relist.

We also booted the Zig 0.17.1 node image in an isolated ARM64 VM
with the signed Darwin host from `v1.36.6-79e29ef3`. Kubelet reported
EventedPLEG off. The relist interval counter advanced from 168 to 313
in 145 seconds. A container wrote a marker to an emptyDir, exited
successfully and saw the marker after its first restart. A ConfigMap
mount and reads and writes across ten emptyDir volumes passed. A
Deployment scaled from one to two ready pods with distinct addresses.
This boot used local assets and ran Flannel, so it only tests
functionality. The node image occupied 35,459,072 bytes, 4 KiB less
than the preceding query parameter build.

## Short cgroup reads on ARM64

The shared v1.36.6 build lets cAdvisor and opencontainers/cgroups
read small counters into a 512-byte stack array. Each keeps its own
file opener and closes the descriptor after reading. Reads continue
until EOF or an error. When the array fills, the reader copies its
contents into a growing buffer and continues on the same descriptor.
The kubelet still reads fresh values on the original schedule.

We ran the same Linux ARM64 tests on the sources from `b024073` and
the revised sources. Temporary files exercised lengths from zero
through 32,769 bytes, including both sides of the buffer boundary.
The tests also checked missing files, directories, binary data,
whitespace and a limit changing from `max` to a number.

In a diskless VM with one vCPU, we mounted cgroup v2 read-only and
read `cgroup.controllers` 3,000 times per sample in AB BA order.
Each iteration checked the result against the file contents.

| Reader | Build | µs/read | Bytes allocated/read | Allocations/read |
| --- | --- | ---: | ---: | ---: |
| cgroups | Previous | 5.627–5.675 | 1,880 | 10 |
| cgroups | Revised | 5.243–5.357 | 344 | 8 |
| cAdvisor | Previous | 9.201–9.230 | 1,896 | 9 |
| cAdvisor | Revised | 8.032–8.183 | 296 | 6 |

The XZ node image shrank by one 4 KiB block to 35,459,072 bytes.
These are per-read measurements and a local image size. The effect
on whole-cluster memory and CPU remains unmeasured.

## Kubelet volume snapshots on ARM64

After system rollout and 145 seconds to settle on the staged
`v1.36.6-ba29f69f` guest, we collected two kubelet allocation profiles
around three consecutive 48-second CPU profiles. The sampled difference
attributed 7.52 MiB to `GetVolumesToMount`, 4.51 MiB to
`GetAllMountedVolumes` and 4.01 MiB to `GetUnmountedVolumes`.
These are cumulative allocations over the interval. The profiles
also include the cost of serving the diagnostic requests.

The shared v1.36.6 builder checks and adapts four files in
[the kubelet volume manager](https://github.com/kubernetes/kubernetes/tree/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/kubelet/volumemanager).
The reconciler and desired state populator supply a local array for up
to 16 entries per call. Each scan still takes a read lock and builds
a fresh list, then releases the lock before processing entries. More
than 16 volumes trigger the original capacity estimate. A volume
shared by multiple pods can still grow the list. Other implementations
keep using the existing interface. The actual state cache allocates
detach storage only on finding the first unmounted volume.

The upstream cache, reconciler and populator suites passed on macOS
ARM64. The additional tests cover wrapped implementations, uncertain
mounts, shared volumes, empty results and capacity overflow.

We ran `BenchmarkVK8SVolumeSnapshots` with Go 1.26.10, one execution
slot, 50,000 iterations per sample and AB BA order. Each iteration
lists desired, mounted and unmounted volumes with one pod per volume
and no pending detaches. We used the original three methods on
`6d4bb97` and the first buffered polling calls at `148a1de`. The
benchmark's unbuffered case on the new build already includes lazy
detach allocation, so it only isolates the two caller buffers.

| Volumes | Build | µs/iteration | Bytes/iteration | Allocations/iteration |
| ---: | --- | ---: | ---: | ---: |
| 5 | Previous | 1.722–1.737 | 2,816 | 3 |
| 5 | Revised | 0.519–0.561 | 0 | 0 |
| 32 | Previous | 11.712–11.840 | 19,200 | 3 |
| 32 | Revised | 9.486–10.149 | 14,336 | 2 |

These measurements exclude the operations performed on each list.
They do not establish a change in whole-cluster footprint.

### Sizing the buffers for a default node

We repeated the kubelet profile on a signed staged build from
`148a1de`. The two builds used the same kernel, initramfs, base
disk, control-plane disk and DNS layer. In both runs we checked
the mounted node image and local pod networking. Each profile
included three 48-second CPU requests and the surrounding allocation
profiles. We read kubelet metrics at the start and end of the
145-second interval.

| Kubelet metric | ba29f69f | 3dbd33ed |
| --- | ---: | ---: |
| Allocated bytes | 73,044,176 | 49,283,256 |
| Allocations | 687,869 | 347,245 |
| Process CPU seconds | 1.00 | 0.89 |
| Pod lifecycle relists | 145 | 144 |

Both guests reported three ConfigMap, six host path and two projected
volumes in both desired and actual state. The original eight slots
were insufficient. The second sampled allocation profile still
attributed 9.02 MiB and 4.01 MiB to the desired and mounted lists.
The cgroup scan fell from 19.01 MiB to 3.00 MiB in those profiles.
The second guest also included the delayed queue and cgroup changes.
One boot each cannot isolate their effects.

After profiling the second guest, OpenAPI field help, ConfigMap
creation and readback and scaling a Deployment to two replicas passed.
A pod mounted ten empty directories, a ConfigMap and the guest's
BusyBox executable. It read the ConfigMap value, wrote a distinct
value to each directory and read all ten back three seconds later.
Deletion and API readiness passed, and no test processes remained.

We increased the caller arrays to 16 entries to cover this default
and a few extra mounts. `TestVK8SVolumeSnapshotsDefault` checks for
zero heap allocations in the three queries with 11 volumes. With
the same AB BA benchmark settings as above we measured the cost of
the larger arrays at either side of the new threshold.

| Volumes | Slots | µs/iteration | Bytes/iteration | Allocations/iteration |
| ---: | ---: | ---: | ---: | ---: |
| 5 | 8 | 0.530–0.535 | 0 | 0 |
| 5 | 16 | 0.576–0.616 | 0 | 0 |
| 11 | 8 | 3.458–3.553 | 4,736 | 2 |
| 11 | 16 | 1.196–1.217 | 0 | 0 |
| 32 | 8 | 10.033–10.174 | 14,336 | 2 |
| 32 | 16 | 10.004–10.047 | 14,336 | 2 |

The larger arrays take more stack space. The five-volume case took
longer, and the 32-volume timings overlapped. These results cover the
query functions. The staged guest above used the eight-entry arrays.

## Kubelet cgroup scans on ARM64

In Kubernetes v1.36.6 the Linux kubelet
[records one mount per controller](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/kubelet/cm/helpers_linux.go#L262-L285).
All cgroup v2 controllers share a root. During pod cleanup,
[GetAllPodsFromCgroups](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/kubelet/cm/pod_container_manager_linux.go#L257-L312)
reads each of the three QoS directories on every mount. The shared
build now visits each distinct mount path once per call. This keeps
separate hierarchies visible and retains the original directory
filtering, systemd name conversion and error handling. A change to a
directory after its scan can wait until the next cleanup. The set
of visited paths is local to the call. The builder checks the source
hash before editing and restores the original file after building.

We ran the upstream `TestIsCgroupPod` and the new `TestVK8SPodMounts`
in a diskless 512 MiB Linux ARM64 VM. Both passed twice. The fixture
exercises repeated and separate mounts, missing directories, a
symlink, a rename between calls and a non-directory error.

`BenchmarkVK8SPodMounts` puts one pod directory and 60 ordinary files
in each QoS directory on tmpfs. With one vCPU, Go 1.26.10, 150 calls
per sample and AB BA order, the two runs per build gave these ranges.

| Controllers on one mount | Build | µs/call | Bytes/call | Allocations/call |
| ---: | --- | ---: | ---: | ---: |
| 1 | Previous | 41.9–43.1 | 23,537 | 436 |
| 1 | Revised | 47.0–52.2 | 23,537 | 436 |
| 8 | Previous | 313.4–325.4 | 185,494 | 3,474 |
| 8 | Revised | 44.8–46.5 | 23,537 | 436 |

One-controller timings were slower in these short runs. Eight
controllers needed 87.3% fewer allocated bytes for this operation.
The fixture measures directory scanning in isolation. It omits kernel
cgroup file generation and other work in the kubelet sync loop.

## Delayed work queues on ARM64

The shared v1.36.6 builder checks the hash of
[client-go's delaying queue](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/client-go/util/workqueue/delaying_queue.go#L147-L158)
and restores the source after building. Queues using the standard
typed queue and real clock now start their worker, ten-second ticker
and 1,000-entry channel on the first positive delay. The caller records
the deadline before starting the worker. Immediate adds still count
retries. Once started, the original loop handles all pending items and
continues until shutdown. Shutdown uses the same sync.Once to wait
for startup or prevent it entirely.

The upstream suite passed normally and with the Go race detector.
Ten further race-enabled runs tested immediate adds, concurrent first
delays, replacing a long delay with a shorter one and concurrent
shutdown. With Go 1.26.10 on macOS ARM64 and one execution slot,
`TestVK8SDelayCost` processed one immediate item per unnamed queue,
waited 100 ms and forced GC. Three fresh processes per build in
AB BA AB order gave these ranges for 128 live queues.

| Metric | Previous | Revised |
| --- | ---: | ---: |
| Extra goroutines | 128 | 0 |
| Extra heap bytes | 1,356,528–1,356,848 | 131,584–131,632 |

Four fresh API servers per build returned matching OpenAPI hashes
and table columns. Mean Go heap after GC fell from 38.45 to 38.07 MiB
at readiness and from 56.10 to 55.46 MiB after JSON reads, then rose
from 57.36 to 57.57 MiB after protobuf reads. The ranges overlap at
every stage. CRD creation, schema changes, removal, server-side apply
and `kubectl explain pod.spec` passed.

We also started fresh native API servers with Kine, controller manager
and scheduler in AB BA order. After ten seconds both original runs
had 26 delayed workers in the API server and 60 in the controller
manager and scheduler combined. Both revised runs had two and four
respectively. The three HTTPS health checks passed. Over the next
35 seconds summed CPU time including Kine was 0.06 seconds in both
original runs and 0.06 and 0.07 seconds in the revised runs. With
0.01-second counter resolution we observed no clear CPU saving.

The Zig 0.17.1 XZ node image grew 4 KiB to 35,459,072 bytes.
These are build and native process diagnostics. The production
guest and its measured footprint remain unchanged.

## Idle work queue metrics on ARM64

The shared Kubernetes v1.36.6 build checks the hash of
[client-go's work queue](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/client-go/util/workqueue/queue.go#L351-L370)
before adapting its unfinished work metrics loop. Upstream wakes
every 500 ms for each queue with metrics. The adapted loop exits after
publishing zero unfinished work and zero longest processing time when
no worker is processing an item. The next successful Get starts a new
loop. Both transitions use the queue lock. Once shutdown takes that
lock, draining items cannot restart the loop.

The first sample after a restart can take a full period. Busy queues
retain the original interval. Intermittent bursts can incur the cost
of starting another goroutine and ticker. Fake clocks and custom
queueMetrics implementations keep the original loop. Retry delays
and informer delivery are independent of these metrics.

The upstream work queue suite passed with and without the Go race
detector. Ten additional race-enabled runs covered repeated wakeups,
two workers, final zero gauges and concurrent draining shutdown.
The tests run through `tests/proxy_multicall.sh KUBERNETES_SOURCE.tgz`.
Set `VK8S_QUEUE_COST=1` and use verbose Go test output to see the
optional idle sample in `tests/workqueue/cost_test.go`.

On macOS ARM64 we used Go 1.26.10, one execution slot and 128 named
queues. Each processed one item. After a second to settle we counted
unfinished work gauge writes over six seconds. Three runs per build
in AB BA AB order gave 1,467–1,536 writes and 128 idle goroutines
before the change, zero writes and zero idle queue goroutines after.
Median CPU for the whole test process fell from 7.04 to 6.37 ms.

We also ran native API servers with fresh Kine databases and the
paired controller manager and scheduler in AB BA order. We used
loopback TLS, a temporary Unix socket, one Go execution slot, GOGC 60,
a 240 MiB soft limit and no nodes. Ten seconds after starting the
pair, goroutine profiles counted the following metrics loops in both
trials of each build.

| Process | Previous | Revised |
| --- | ---: | ---: |
| API server | 27 | 1 |
| Controller manager and scheduler | 60 | 2 |

Over the following 35 seconds, summed process CPU including Kine
was 0.10 and 0.11 seconds before, 0.06 seconds in both revised runs.
The per-process counters resolve only 0.01 seconds. All three HTTPS
health checks passed. These short trials cannot establish a VM CPU
reduction. The Zig 0.17.1 XZ node image grew 4 KiB to 35,454,976 bytes.

## Informer event queues on ARM64

The shared v1.36.6 executable starts each client-go informer listener
with zero queue slots. The listener already hands off its first event
directly. If another arrives before that handoff completes, the pinned
`RingGrowing` allocates 16 slots and doubles as needed. The upstream
queue remains unbounded and retains its capacity after a burst. The
builder checks the source digest and restores the file after the build.

On macOS ARM64, 10,000 registrations and removals using the pinned
client-go code allocated 19,327 bytes per registration with the original
1,024 slots and 888 bytes with zero slots. The comparison used a Go
source overlay to restore just the upstream informer file. The result
measures allocations during registration. Actual savings depend on
the number of listeners and their backlogs.

For scale, the four local API server profiles with shared table printers
below attributed an average of 587 KiB of live heap to initial listener
buffers, both at readiness and after discovery. These profiles sampled
allocations at a 64 KiB interval before the queue change. They exclude
the other Kubernetes processes. The node disk built with Zig 0.17.1
stayed at 35,442,688 bytes after repacking with the queue change.

`tests/proxy_multicall.sh` exercises the generated source. The queue
test withholds the reader until 4,097 notifications have been sent,
checks the pending count and verifies every notification in order.

## Inlining in the two shared ARM64 executables

The v1.36.6 builder passes `-gcflags=all=-l -gcflags=std=` in that
order for the eight-command Kubernetes executable and the containerd
and ctr pair. Go 1.26.10 uses the last matching flag for each package.
The first flag disables inlining and the second restores compiler
defaults for the standard library, including the runtime. The separate
worker, control plane and shim keep their previous settings. All
containerd plugins remain available.

| Linux ARM64 | 94c4d84 | Revised |
| --- | ---: | ---: |
| Kubernetes executable, bytes | 136,904,969 | 132,776,201 |
| Containerd executable, bytes | 46,793,006 | 43,516,206 |
| Node image, KiB | 36,800 | 34,612 |

Both Zig versions produced the listed executable sizes. The disk
comparison used Zig 0.17.1 and changed just these two files in the
same tree with 1 MiB XZ blocks. The 2,188 KiB saving applies to this
node image. The published guest and production measurements are
unchanged.

Two local boots on macOS ARM64 used the same staged assets except for
the node image. We ran the revised build first. Each guest passed
readiness, DNS, OpenAPI v2, `kubectl explain pod.spec`, watch replay
and 300 ConfigMap creates. Both mounted a ConfigMap, Secret, hostPath
and emptyDir in two successive pods. The sorted `ctr plugins ls`
outputs matched, including healthy CRI, Bend and overlayfs entries.

| Local diagnostic | 94c4d84 | Revised |
| --- | ---: | ---: |
| Host VMM CPU seconds over 120 seconds | 3.43 | 3.87 |
| Kine user and system ticks | 10 | 43 |
| Median list time in two batches of 24, ms | 27.82, 29.70 | 30.91, 28.64 |
| Elapsed time for 300 creates, seconds | 0.801 | 0.531 |

The observer pod sampled from guest uptime 123 seconds on the previous
build and 115 seconds on the revised one. CPU rose in this pair. Kine
used the same executable in both guests. A second comparison starting
at 130 seconds of uptime stopped during the revised run when host
memory fell below the test reserve. The partial pair is excluded.
Repeat the CPU comparison before release. Only the disk saving has
been established.

## Earlier seven-command ARM64 build

The earlier v1.36.6 builder passed `-gcflags=k8s.io/...=-l` to Go 1.26.10
when linking all seven commands. This disables inlining inside packages
whose import paths match `k8s.io/...`. It keeps the standard library,
Go runtime and separate role builds on their original compiler settings.
The build still includes the runtime's function and source locations.
Both supported Zig versions produced the same file sizes, with a
separate SHA-256 pin for each toolchain.

| Linux ARM64 | Original | Reduced inlining |
| --- | ---: | ---: |
| Executable, bytes | 149,815,561 | 136,118,537 |
| Node disk with Zig 0.17.1, KiB | 44,516 | 42,244 |

We changed only the executable on the node disk and used the same
1 MiB XZ blocks. The executable shrank by 9.1% and the disk by 5.1%.
The other role disks were unchanged.

We ran one complete comparison on macOS ARM64 using locally staged
guests, Zig 0.17.1 and a hostPID observer. Two earlier control attempts
stopped at host resource guards and are excluded. Both complete boots
passed node, API, CoreDNS and kube-proxy readiness, DNS lookup, OpenAPI
v2 and v3 fetches and `kubectl explain pod.spec`. Each ran three batches
in separate namespaces. Each batch verified watch replay for a create,
update and delete, created 300 ConfigMaps with 1 KiB values using two
clients, then ran two rounds of 24 lists at resource version zero,
24 ordinary lists and 60 individual GETs.

| Diagnostic | Original | Reduced inlining |
| --- | ---: | ---: |
| CPU seconds during all three batches | 10.77 | 10.62 |
| Elapsed seconds during all three batches | 22.89 | 22.82 |
| Ordinary list, median of six round medians in ms | 31.27 | 29.08 |
| Individual GET, median of six round medians in ms | 0.725 | 0.830 |
| Physical MiB just before the workload | 700.3 | 700.7 |

We sampled summed host process CPU time and physical footprint about
twice per second. The timing differences and the small increase in
physical footprint come from one pair. Only the disk reduction is
established. These builds are outside the production benchmark.

## kubectl help initialization in ARM64 guests

Go runs kubectl's package initializers in every command linked with it.
Formatting the first translated example made each new process compress
two embedded message files into a ZIP and immediately unpack a catalog.
The v1.36.6 ARM64 builder now gives gettext direct access to the selected
files. The worker-only build has no kubectl and keeps its previous pins.

All 336 entries in each of the default and US English PO files return
the input string unchanged. The builder checks both files by SHA-256.
For those locales a singular request returns the input and the first
plural request initializes gettext once. Plurals need the catalog because
gettext handles known singular-only keys and missing keys differently.
All other supported languages still load their translations on demand.

When adding a version, review both catalogs before updating the hashes.
If either contains translations, contexts or plural forms, use the direct
catalog path for that locale. Run `tests/storage.sh` with the pinned
Kubernetes and Kine archives. It includes upstream i18n tests and checks
both message files for every supported language. `TestEnglishIdentity`
checks all entries and concurrent plural requests. The package passed
with and without the Go race detector.

On macOS ARM64 with Go 1.26.10, three runs of 16 loads and one singular
lookup per load gave these medians for the default catalog.

| Loader | Time per load | Bytes allocated | Allocations |
| --- | ---: | ---: | ---: |
| Upstream | 5.60 ms | 4,250,241 | 14,107 |
| Direct files with deferred English parsing | 479 ns | 272 | 7 |

In disposable ARM64 VMs, we also ran the guest's shared executable as
`kubelet --version` with Go initialization tracing enabled in a test pod.
The total bytes allocated during package initialization fell from
20,097,856 to 15,681,504 (22.0%). The kubectl options package accounted
for 4,377,736 bytes before and 440 bytes after. Those are cumulative
allocations during startup. They cannot establish a change in retained
heap, idle CPU or production VM footprint.

Both shared Zig builds and the separate control-plane build matched
direct Go builds byte for byte. The shared executable stayed at
149,815,561 bytes. With the same remaining inputs and 1 MiB XZ blocks,
the node image went from 45,592,576 to 45,580,288 bytes. A local guest
booted with that image, reached API, node, proxy and DNS readiness and
printed localized kubectl help in English and Simplified Chinese.
These guest changes need a release before they reach plain installs.

## Selective package initialization on ARM64

For two builds of the same version, run
`scripts/bench/guest-init.sh VK8S KERNEL VK8S.CPIO BASE.IMG CONTROL.NODE.IMG TRIAL.NODE.IMG`
with a signed ARM64 host. It boots each read-only disk separately
with one vCPU and 384 MiB. It runs all eight names against the shared
executable with `GODEBUG=inittrace=1`, sums startup allocations and
compares SHA-256 hashes of both help streams after removing Go traces.
A difference requires review. This checks only startup and help.

The control reproduced the `5bb7a0b` Kubernetes executable byte for
byte. A temporary Go 1.26.10 build overlay selected initialization
tasks by command name and transitive imports from `go list -deps`.
It kept the standard library, included both controllers for the
paired path and ran all tasks for unknown commands. It looked up
each task's first function by package at startup. The compressed
file grew from 20,737,236 to 20,786,200 bytes.

Each control command initialized 1,257 packages and allocated about
14.8 MB during initialization. In the trial kubelet allocated 8.86 MB,
the API server 9.73 MB, the controller manager 11.23 MB and kube-proxy
7.52 MB. Most of the allocation difference did not translate into
physical memory savings. With the four commands paused in help output
by the [window probe](../../scripts/bench/guest-window.sh), we measured
the following at the default 64 KiB fault window in four separate
512 MiB boots.

| Build in run order | Shared executable resident union, KiB | VMM physical footprint at 9 s, KiB |
| --- | ---: | ---: |
| Control | 79,804 | 234,224 |
| Trial | 89,772 | 225,072 |
| Trial | 89,644 | 227,136 |
| Control | 79,736 | 233,392 |

The VMM averaged 7.52 MiB less while the executable occupied 9.71 MiB
more resident memory. These short probes cannot predict idle cluster
memory. All eight commands exited successfully, but kubeadm lost 28
long options and kube-proxy lost 25, including cAdvisor flags.
Package initialization can register options outside a command's direct
import tree. We discarded the overlay and kept normal Go initialization.

## CoreDNS sharing experiment on ARM64

A local test linked all CoreDNS 1.14.2 plugins into the seven-command
executable. We restricted the CoreDNS flag registration to its own
command name. The experiment used Kubernetes' vendored versions for
overlapping packages and added 554 packages from the CoreDNS graph.
The cgo build used `datadog.no_waf` to match the upstream non-cgo build
for that dependency.

With the previous translation loader, this increased executable size
from 149,815,561 to 170,918,153 bytes and packed node size from
45,592,576 to 49,549,312 bytes. In a separate fresh compact guest the
CoreDNS image used 19,452 KiB in the shared layer store, of which
18,320 KiB was the largest layer. Other pods may share the smaller
layers.

We patched the running Deployment in an isolated VM to use the imported
pause image with the executable, loader and libraries mounted read-only.
The plugin list matched the stock image byte for byte. A pod resolved
the Kubernetes API Service and a custom DNS template record, then
reached the API through the Service.

The extra packages also initialized in kubelet. Its initialization
trace showed 22,293,896 and 22,281,448 bytes allocated in two runs,
up from 20,097,856. The trial still pulled the stock image before
patching the Deployment. No whole-cluster saving was measured. The
release build then used the stock image. Shipping the trial
would need a reproducible dependency set, a fallback for older workers
and checks on the cost of initializing the plugins in every command.

### Isolating DNS initialization from the eight existing commands

We tested CoreDNS 1.14.2 in the Linux ARM64 Kubernetes 1.36.6
executable with kube-router. The two groups are all eight original
commands together and CoreDNS alone. Keeping the original group
intact preserves indirect registrations that were missing in the
[per-command experiment](#selective-package-initialization-on-arm64).
The combined graph added 553 packages. All the original packages
except the dispatcher's main package kept their imports. The build
uses Kubernetes' vendored versions of common dependencies, including
the DNS library dependencies already used by kubeadm.

| Bytes | Control | Trial |
| --- | ---: | ---: |
| Shared executable before compression | 132,841,737 | 151,519,497 |
| Node image | 35,459,072 | 38,846,464 |
| Separate main CoreDNS layer in the probe | 11,636,736 | 0 |
| Node image plus that layer | 47,095,808 | 38,846,464 |

These two files could save **7.87 MiB** if the Deployment can run
from the shared executable without pulling the stock image. The
node image grew by 3.23 MiB, which would also affect workers that
never run DNS. We verified the packed executable by extracting it
and comparing every byte. The trial node image SHA-256 was
`f5c8e878d519bd4cfdc6c87c7eb9f413ec3d343230d73bd44207fb0a6dcbf4e1`.

We booted the customized Hadron kernel with 384 MiB and one vCPU
twice. The control mounted the original DNS layer and the trial
used the node disk alone for DNS. Both used the same base image.
All eight commands returned identical stdout and stderr for help
after filtering initialization traces. All eight reported 1,257
initializing packages per command in both boots. Kubelet allocated
14,804,648 bytes in the control and 14,801,256 in the trial.
CoreDNS reported 588 versus 638 initializing packages and allocated
5,660,760 versus 5,695,432 bytes. Both printed the same version
and plugin list and answered a local A query from the hosts plugin.

These allocations measure startup activity. They do not measure
resident memory, idle CPU, or a full install. The experiment depends
on private Go runtime internals and changed library versions. The
stock image was the default at the time. A release would need a supported
initialization strategy, checks on the Kubernetes plugin and custom
Corefiles in a real Deployment, compatibility with existing workers
and a cold install that never fetches the separate image.

#### Repeating the initialization probe

Use an empty scratch directory `$W` with an absolute path, the pinned
Kubernetes archive `$KUBE_TGZ`, Go 1.26.10 and Zig 0.17.1. A second
build from fresh sources reproduced the trial executable with SHA-256
`5c1cae285291e9151405f62523a06111a3d5be9980115b0902d5be7fc3e79579`.
The helper uses the release
Bend source adaptations and downloads the pinned router inputs.
Keep the scratch directory outside the Kubernetes tree.

```sh
set -eu
bend host/multicall.bend -o "$W/multicall"
"$W/multicall" shared-source "$KUBE_TGZ" "$W/base"
base=$(echo "$W"/base/kubernetes-*)
export GOOS=linux GOARCH=arm64 GOMAXPROCS=1
export CGO_ENABLED=1 CC='zig cc -target aarch64-linux-gnu.2.17'
export CGO_CFLAGS='-O2 -g0' CGO_LDFLAGS='-O2 -g0'
tags=selinux,notest,grpcnotrace
fmt='{{.ImportPath}} {{.Standard}} {{join .Imports " "}}'
go -C "$base" list -mod=vendor -deps -tags="$tags" -f "$fmt" \
  ./cmd/vk8s-multicall >"$W/before"
tags=$tags,datadog.no_waf
# Stage only in the private source tree created by shared-source.
"$W/multicall" dns-source "$base" "$W/base"
trial=$base
go -C "$trial" list -mod=vendor -deps -tags="$tags" -f "$fmt" \
  -overlay="$W/base/dns/overlay.json" ./cmd/vk8s-multicall >"$W/after"
python3 scripts/bench/dns-init.py "$W/before" "$W/after" \
  "$W/base/dns/overlay.json" "$W/init"
go -C "$trial" build -p 1 -mod=vendor -buildvcs=false -trimpath \
  -tags="$tags" -ldflags="$(cat "$W/base/ldflags")" -gcflags=all=-l \
  -gcflags=std= -overlay="$W/init/split.json" -o "$W/kubelet" ./cmd/vk8s-multicall
```

The graph and runtime hashes restrict the overlay to the tested
inputs. The generated runtime file stays in scratch space. Replace
only `kubelet` in a scratch copy of the node tree and repack with
the same 1 MiB XZ blocks. Run the following on an idle Mac with
the signed ARM64 host and the matching guest files.

```sh
scripts/bench/guest-init.sh "$vk8s" "$kernel" "$cpio" "$base_img" \
  "$control_node" "$trial_node" "$stock_dns_layer"
```

### Generating the shared CoreDNS entry points in Bend

The complete ARM64 v1.36.6 guest build resolves CoreDNS only on
a shared executable cache miss. The source probe above uses the
same staging function. It adds entries to the private vendor tree,
so use a fresh shared-source directory. The builder checks the
CoreDNS module sum and the SHA-256 of go.mod, go.sum and
coremain/run.go. It runs Go's dependency listing for Linux ARM64
with cgo off, matching the upstream command. The package list digest
covers import names and module-relative source paths.

The helper in `scripts/guest/dns-overlay.py` leaves existing Kubernetes
packages in place and maps the remaining files from Go's module cache.
The final cgo build includes `datadog.no_waf` to match the upstream
non-cgo dependency. It uses the stock Go runtime. The experimental
init overlay above stays outside the release build.

Bend generates the launcher with the full plugin import and a direct
call to coremain.Run. Only the coredns command registers coremain's
global flags. The original eight numbered entries retain their indices.
The generated files matched the earlier probe byte for byte. Appending
a newline to the upstream file failed the digest check before either
output was created.

The node role receives `vk8s-dns-v1` only after the executable matches
the compiler-specific pin. The managed single-node plan can then run
CoreDNS from the shared executable. The regular DNS layer remains
available for fallback and worker expansion. A worker-only or partial
build omits the marker.

### CoreDNS watching the Kubernetes API on ARM64

We built another shared executable from the same source tree using
the stock Go 1.26.10 runtime. Use the build command above with
`-overlay="$W/base/dns/overlay.json"` in place of the init overlay.
This keeps the dispatch and CoreDNS flag registration changes.
The executable occupied 151,257,353 bytes with SHA-256
`f3c6fbac3cf723577ff34c45ef9195f2a2aad2de73f2543be879fba7b88ef866`.
The verified node image occupied 38,789,120 bytes with SHA-256
`d03fdf3b94547f8819114d61aac5895a7df7f9e2a80aefcfac41db6a213e8b0b`.
It saves 7.92 MiB compared with the original node image and main
DNS layer together, assuming a fresh install can omit that layer.

The eight help comparisons, CoreDNS version, plugin list and hosts
lookup passed in `guest-init.sh`. With stock Go the shared commands
initialized 1,540 packages each. Startup allocations in bytes were
14,805,304 and 16,930,536 for kubelet, and 5,660,456 and 16,938,712
for CoreDNS, comparing separate DNS with shared DNS in each case.

We then booted a 512 MiB VM with one vCPU, the customized Hadron
kernel, Kine on SQLite, the API server and CoreDNS. Every boot used
new keys, a loopback-only Corefile, read-only disks and an ephemeral
database. The probe checks the Kubernetes Service address, creates a
Service, matches the address returned by the API to its DNS A record,
deletes it and waits until its address disappears. It also checks
PodSpec in OpenAPI v2 and v3. It hints away unmapped executable pages
once per file and samples the Mac VMM's physical footprint nine
seconds later. A final Kubernetes Service lookup and API readiness
check follow. CPU seconds cover the entire boot through poweroff.

Run each sample separately on an idle ARM64 Mac. The optional final
argument mounts the stock layer as a fourth disk, so the control
runs its own CoreDNS executable. The other builds dispatch through
the shared node executable.

```sh
scripts/bench/guest-dns.sh "$vk8s" "$kernel" "$cpio" "$base_img" \
  "$control_node" "$control_plane" "$stock_dns_layer"
scripts/bench/guest-dns.sh "$vk8s" "$kernel" "$cpio" "$base_img" \
  "$standard_node" "$control_plane"
scripts/bench/guest-dns.sh "$vk8s" "$kernel" "$cpio" "$base_img" \
  "$trial_node" "$control_plane"
```

The six historical runs below used the script at `6155269`. That
version started Kine on `/tmp/kine.sock` and loaded only the balloon
module after early boot. All six boots passed, in the order shown. Guest counters are
components of guest memory and overlap the host measurement.

| DNS executable | VMM at 9 s, KiB | Guest anonymous, KiB | Guest cached, KiB | VMM CPU seconds |
| --- | ---: | ---: | ---: | ---: |
| Separate | 383,169 | 133,640 | 173,588 | 7.406 |
| Shared, stock Go | 360,689 | 144,904 | 141,964 | 7.912 |
| Shared, init overlay | 348,977 | 128,940 | 153,148 | 7.913 |
| Shared, init overlay | 347,041 | 128,572 | 153,132 | 7.872 |
| Shared, stock Go | 358,257 | 144,280 | 142,136 | 7.870 |
| Separate | 374,241 | 127,268 | 174,000 | 8.357 |

Compared with separate DNS, sharing with stock Go averaged 18.78 MiB
less VMM memory. Guest file cache fell by 31.00 MiB and anonymous
memory grew by 13.81 MiB. The init overlay averaged 29.98 MiB less
VMM memory than separate DNS. Mean boot CPU time ranged from 7.88
to 7.89 seconds across the three builds. Two samples per build
cannot establish an idle CPU change.

On December 17 we updated the script to load the guest's complete
late module list before key generation and use the exact socket
`unix:///var/lib/vcluster/kine.sock` required for local client sharing.
The script now prints the count of matching entries in `/proc/net/unix`
after the test. This count includes the listener. It does not measure
the number of watches.

We ran the updated script once per layout on the customized Hadron
kernel with the staged `v1.36.6-08a43e29` base, initramfs and control
plane. The shared run used its node image. The separate run used the
earlier eight-command node image and the separate DNS layer. Both
passed the service, schema and readiness checks and reported five
Kine socket entries.

| Layout | VMM physical KiB | AnonPages KiB | Cached KiB | Boot CPU seconds |
| --- | ---: | ---: | ---: | ---: |
| Shared, stock Go | 360,001 | 129,804 | 146,208 | 3.168 |
| Separate | 379,105 | 118,952 | 177,432 | 3.733 |

This pair used a different kernel and setup from the earlier six
runs. Compare the layouts within each experiment only.

Stock Go avoids the private init hook. Its extra initialization can
also cost memory in kubelet, the controller process and other commands
missing from this probe. A subsequent [cold cluster and awake
measurement](production-footprint.md#shared-coredns-and-the-customized-kernel-2026-12-17)
used the actual Deployment and normal service account. A live worker
expansion test remains outstanding. No production pin has changed.

The guest checks for a `vk8s-dns-v1` file beside kubelet containing
`coredns-1.14.2-arm64-v1` followed by a newline. Only a fresh managed
single-node boot with the default manifest and the local proxy can
use this path. The guest verifies the shared binary's version and
architecture, then mounts it and its dependencies read-only into the
existing pause image. The Deployment keeps its normal service account,
probes and configuration. An initial build waited for rollout during
boot. Its pod could not reach the API until network policy synchronized,
so the wait expired and the guest pulled the separate DNS layer.
The guest now applies the Deployment during boot and starts a one-shot
rollout check after the first successful policy sync opens pod traffic.
An unsupported binary or failed apply uses the stock manifest. A failed
rollout restores only the Deployment if it still runs the local command.
Before admitting a worker, the guest restores the
stock Deployment and waits for readiness. This leaves the Service
and ConfigMap in place. `tests/local_network_e2e.sh` checks the switch
when the starting cluster uses shared DNS.

## Shared kube-proxy on ARM64

The `proxy-source ARCHIVE WORK` command prepares the Kubernetes portion
of the combined guest build without fetching kube-router.
It verifies the Kubernetes archive and both kubeadm source files before
adapting the proxy installer. Run `tests/proxy_multicall.sh KUBERNETES_SOURCE.tgz`
with Go 1.26.10 to build the seven commands natively and compare kubeadm's
printed manifests offline. The test uses an internal environment variable
only for the candidate addon invocation. A custom image repository or an
unknown selector keeps the upstream image.

The managed bridge path keeps kubeadm's DaemonSet, service account, RBAC, ConfigMap
and command. It uses the already imported pause image with pulling disabled.
The pod overrides that image's non-root user and group to run the privileged
proxy as root. Four read-only mounts supply the executable, networking
tools, loader and ARM64 libraries. The name inside the pod selects the
kube-proxy entry point even though the file on the guest is called kubelet.

With Zig 0.17.1 and Go 1.26.10 the ARM64 executable grew from
147,587,337 to 149,815,561 bytes. We replaced just the executable
in the OpenAPI v2 candidate and packed the same files with 1 MiB XZ blocks.
The node disk grew from 44,044 to 44,520 KiB. The control-plane disk
stayed at 8,496 KiB. In the archived [Zstd layer comparison](footprint-2026-12-11.md#arm64-xz-shared-layers-2026-12-13),
the kube-proxy image accounted for 24,460 KiB of SquashFS files unique
to that image among the four addons. This is potential disk space to
recover on a fresh machine. Existing cached layers can remain on disk.

Both Zig versions reproduced the pinned binaries with the guest builder
and a separate Go build. After extraction, all six installed paths matched
their corresponding executable. A temporary macOS ARM64 API server with
Kine accepted four kubeadm installs in order. The original, shared,
repeated shared and restored original DaemonSets retained one UID with
generations 1, 2, 2 and 3. Restoring the original removed all four mounts.
This loopback test had no kubelet.

Only the managed single-node bridge uses this entry point. The guest
probes the executable with the proxy basename and checks its version.
Missing tools, a rejected version or a failed local rollout cause kubeadm
to install the standard proxy. Before starting Flannel for a worker join,
the guest reinstalls the standard proxy and waits for rollout. A failure
leaves the expansion marker in place for retry. A restore, a multi-node
boot or a different Kubernetes version uses ordinary kubeadm.

Run `bend tests/local_network.bend` and `python3 tests/local_network.py`
for boot plan and retry checks. The disposable VM test is
`tests/local_network_e2e.sh`. The [ARM64 VM checks](production-footprint.md#arm64-vm-compatibility-checks-2026-12-14)
covered Service traffic, DNS, proxy replacement on worker addition,
bidirectional pod traffic and cross-node NetworkPolicy. A separate
`tests/local_network_restart.sh` run covered a same-version cold
restart and certificate rotation with and without a CA change.
Version changes, restore and the production footprint of the new
guest still require validation.

## Built-in OpenAPI v3 discovery on ARM64

The v1.36.6 builder adapts two hash-checked files in the private source
tree. Only the built-in groups registered in `InstallV3` use the new
cache. CRD and aggregator updates keep the upstream handler. A dynamic
update replacing a built-in group also switches to the upstream path.

The first successful JSON encoding releases the handler's reference
to the schema tree. Discovery needs only the hash of the JSON. For
documents of at least 4 KiB it keeps a DEFLATE copy when smaller.
Protobuf conversion uses the original JSON bytes, ETag and timestamp.
The static handler stores each encoding separately so a protobuf read
doesn't pin the JSON input. It applies the same compression rule to
both formats. A Go `sync.Pool` per encoding lets nearby requests reuse
the expanded bytes. GC can discard them, so a later request may have
to inflate a document again. Groups with no traffic keep their original
schema until first use.

### Reading all built-in documents

On macOS ARM64 we loaded all 64 Kubernetes fixtures into fresh handlers,
requested discovery, forced two garbage collections, then read all
groups in one format. We measured the handler's retained heap after
three more collections. Each number is the median of three trials per
build with Go 1.26.10, GOMAXPROCS 1, GOGC 50 and GOMEMLIMIT 300MiB.
These trials did not keep separate references to component definitions.

| After reading all groups | Previous | Only JSON packed after reads | Both formats packed |
| --- | ---: | ---: | ---: |
| JSON retained MiB | 8.95 | 1.60 | 1.60 |
| Protobuf retained MiB | 16.89 | 9.54 | 3.21 |
| First JSON pass, ms | 18.6 | 18.6 | 19.8 |
| First protobuf pass, ms | 243.4 | 256.2 | 307.6 |

Packing both saved 13.68 MiB after the protobuf pass. The first
protobuf pass took 64 ms longer and allocated 19.39 MiB more in total.
The measurement covers the in-process handler only. Memory during a
burst can include packed and expanded documents at the same time.
To exercise full reads in the heap test below, set
`VK8S_SCHEMA_MODE=packed` with `VK8S_SCHEMA_READ=json` or
`VK8S_SCHEMA_READ=protobuf`.

### Native API server after full reads

We compared the previous handler at `1f566d5` (A) with the revised
handler (B) on macOS ARM64. Each run started a fresh API server and
Kine database on a private Unix socket. The order was AB BA BA AB.
We used one Go execution slot, GOGC 60 and a 240 MiB soft limit.
Values are mean `go_memstats_heap_alloc_bytes` in MiB across four
runs per build. We requested garbage collection once at readiness,
twice after JSON reads and three times after protobuf reads.

| API server heap, cumulative requests | A | B | B minus A |
| --- | ---: | ---: | ---: |
| Ready, before discovery | 39.70 | 40.19 | +0.50 |
| v2 JSON and protobuf, then all 47 v3 JSON documents | 61.61 | 56.67 | −4.93 |
| Then all 47 v3 protobuf documents | 68.19 | 58.35 | −9.84 |

The ranges at readiness overlapped. After both v3 formats the new
build retained 14.4% less heap. All eight runs returned matching
response hashes for both formats of v2 and v3 and identical table
columns for Pods, Services, Nodes and Namespaces. A separate test
passed server-side apply, CRD updates and deletion in both discovery
versions, and `kubectl explain pod.spec`. The Linux ARM64 node image
remained 35,446,784 bytes. These measurements cover the API server
in isolation and do not establish an idle VM footprint change.

### Returning idle API server pages after startup

We tested a one-time call to Go's `debug.FreeOSMemory` in a private
macOS ARM64 build of the seven-command launcher at `25c3830`. We also
tried a separate `runtime.GC` immediately before that call. Both ran
12 seconds after launcher initialization. The control did neither.
All runs sampled Go memory statistics at the same times.

Each run used a fresh Kine database, a temporary Unix socket, one Go
execution slot, GOGC 50 and a 640 MiB soft memory limit. The temporary
path bypasses the guest's shared Kine connection. We fetched the v3
discovery index after readiness and checked readiness again after
60 seconds. All six checks at the end passed. The order was A B C C B A.
Values are mean API server physical footprint in MiB from macOS
`proc_pid_rusage`. The last column gives elapsed time for the Go calls.

| Action | 10 s | 12 s, after action | 60 s | Mean elapsed |
| --- | ---: | ---: | ---: | ---: |
| A. Control | 87.53 | 87.56 | 88.71 | — |
| B. FreeOSMemory | 87.20 | 85.60 | 86.97 | 27.8 ms |
| C. GC then FreeOSMemory | 94.72 | 89.33 | 90.25 | 51.1 ms |

Both C runs had completed one fewer automatic collection at ten
seconds. Their larger initial drop did not produce the lowest final
footprint. At 60 seconds B averaged 1.74 MiB below A. The control
already had just 5.04 MiB of idle heap spans left to return, measured
as `HeapIdle - HeapReleased`. Its in-use spans occupied 53.99 MiB,
including 38.71 MiB of allocated objects. Returning idle spans cannot
release unused space within those active spans. We kept the existing
collector policy. This small native trial does not measure guest CPU
or establish a sustained saving in the Linux VM.

### Earlier discovery-only comparison

We loaded all 64 JSON fixtures in Kubernetes `api/openapi-spec/v3`
into fresh handlers, requested discovery once and forced two garbage
collections. Both versions kept all component definitions alive
separately because the API server can share them with other consumers.
The table gives medians of three fresh processes per version on macOS
ARM64 with Go 1.26.10, GOMAXPROCS 1, GOGC 50 and GOMEMLIMIT 250MiB.

| Metric | Upstream cache | Built-in cache |
| --- | ---: | ---: |
| Retained heap increase, bytes | 40,314,560 | 13,304,160 |
| Total allocated including loading fixtures, bytes | 194,410,944 | 204,641,472 |
| First discovery, ms | 108.3 | 131.8 |

This saved 25.8 MiB of retained heap in the fixture. The extra
allocation and compression time come during initial discovery.
The real server builds schemas from routes, serves a different mix
of groups and can receive full schema requests. These figures cannot
predict the production host footprint.

The handler tests in `tests/openapi` compare discovery and JSON hashes,
all 64 JSON payloads, and both protobuf media types for apps/v1.
They exercise concurrent reads, direct reads, replacement and deletion.
They passed with the Go race detector. To run the heap comparison,
set `VK8S_SCHEMA_MODE` to `original` and then `packed` in separate
runs of `tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz -v -run '^TestVK8SStaticHeap$'`.

The Bend builder and a direct Go build using the same cache produced
the same 118,816,930-byte Linux ARM64 executable, SHA-256
`b646ed2f3268aeeb4d49998a93f5e698bdaee729294ecefa5265e45201530fbd`.
All six restored files matched the pinned archive. With the new
executable the XZ control-plane disk grew by 4 KiB to 27,868 KiB.
All extracted files and links matched the inputs. This guest build
has yet to boot in a VM.

### Releasing the v3 startup definitions

The shared ARM64 build checks the hash of Kubernetes v1.36.6
`cmd/kube-apiserver/app/server.go`. After the entire server chain
successfully returns from `PrepareRun`, its installed routes and field
managers own the schemas they need. The command drops the startup
definitions map before entering `Run`. The generator remains available
to later callers of builder3. On a version bump, check that the server
still installs all delegates before this point and that the generator
still provides the fallback when the map is nil.

We compared native macOS ARM64 builds of the seven-command launcher
with and without this change. Each run used a fresh Kine database, a
private Unix socket, one Go execution slot, GOGC 60 and a 240 MiB Go
memory limit. Four pairs alternated order. The table shows mean
`go_memstats_heap_alloc_bytes` after requesting garbage collection.

| API server heap | Previous | Revised | Saved |
| --- | ---: | ---: | ---: |
| Ready, before client discovery | 45.54 MiB | 41.06 MiB | 4.49 MiB |
| After v2 and all 47 v3 documents | 67.87 MiB | 62.95 MiB | 4.92 MiB |

All eight runs returned matching v2 JSON and protobuf hashes, v3 JSON
hashes and table columns. The Linux ARM64 shared executable stayed at
132,776,201 bytes with both supported Zig versions. The node image with
Zig 0.17.1 grew by 4 KiB to 35,446,784 bytes. The heap comparison
excludes VM overhead and other processes. It does not measure the
published cluster.

Run `tests/openapi/after_start.sh MULTICALL_BINARY KINE` with native
executables built for the host. It starts an isolated API server and
SQLite store, creates, modifies and removes a CRD, checks both versions
of discovery, runs `kubectl explain` and verifies server-side apply
field ownership. This passed on the source emitted by `proxy-source`.

## OpenAPI route callback lifetime on ARM64

The v1.36.6 v2 and v3 builders install a callback on the server
configuration to adapt go-restful routes. Referencing the configuration
through the builder in that callback keeps the builder's entire map of
definitions reachable. The ARM64 build now captures the configuration
pointer directly. The callback still reads the current operation handler
on each call. Both changes apply to the control-plane and combined
executables. Worker-only builds keep the upstream files.

On December 15 we compared eight native macOS ARM64 API servers with
fresh Kine stores over Unix sockets. Both builds used the deferred v2
implementation below, the earlier translation loader, one Go execution
thread, GOGC 60 and a 240 MiB soft limit. B changed only the two callback
references. We ran AB BA
BA AB and read `go_memstats_heap_alloc_bytes` after requesting a heap
profile with garbage collection. Each column averages four runs.

| API server live heap | A | B | Savings |
| --- | ---: | ---: | ---: |
| After readiness, before discovery | 54.28 MiB | 47.79 MiB | 6.49 MiB |
| After v2 and v3 discovery | 76.17 MiB | 69.85 MiB | 6.32 MiB |

These are process heap measurements. The production VM footprint
remains unmeasured for this build. All eight servers returned identical
SHA-256 hashes for v2 JSON, v2 protobuf and the set of 47 v3 group
documents. In a separate run both versions reflected CRD creation,
schema updates and deletion. `kubectl explain` returned the updated
field description.

`tests/storage.sh` includes `TestRouteAdapterLifetime`. It keeps each
callback live across garbage collection, checks an unused definition
through a weak pointer and verifies that replacing the operation handler
still works. Both original builders retained the definition. Both
adapted builders passed normally and with the Go race detector.

The Bend builder produced the same two source files as the native
experiment. We rebuilt the combined Linux ARM64 executable with Zig
0.14.1 and 0.17.1 and the separate control-plane executable with Go.
Each build restored both upstream builder files byte for byte. With
the current translation loader and Zig 0.17.1, the node and control-plane
disks remained 44,512 and 8,496 KiB. A disposable VM booted these
disks and passed Pod DNS, Service traffic, v2 and v3 Pod schema checks
and `kubectl explain pod.spec`.

## Built-in OpenAPI v2 on ARM64

### Build the built-in schema on first request

The v1.36.6 ARM64 builder now captures the built-in delegate's routes
and a private copy of its builder configuration at registration. The
builder sets defaults on that copy. The first v2 request builds, prunes
and serializes the Swagger document. Concurrent requests share the
result. A failed build or conversion can retry. A successful conversion
releases the builder and tree. The extension and aggregation delegates
still receive their mutable services and schemas at registration.

We ran eight native macOS ARM64 API servers with temporary Kine stores,
alternating the order within pairs. A used the seven-command build at
`74264e5`, B deferred the built-in v2 build. The order was AB BA BA AB.
Both used one Go execution thread, GOGC 60 and a 240 MiB soft limit.
After readiness we requested a heap profile with garbage collection,
then read `go_memstats_heap_alloc_bytes`. We repeated the measurement
after fetching v2 JSON and protobuf and all 47 v3 group documents.
The table gives arithmetic means across four runs per build.

| API server measurement | A | B |
| --- | ---: | ---: |
| Heap before the client requested discovery, MiB | 62.10 | 53.81 |
| First v2 JSON request over loopback, ms | 125.25 | 207.50 |
| Heap after discovery, MiB | 75.87 | 75.73 |

The 8.29 MiB saving applies before v2 use. A client requesting v2 at
startup can erase the benefit. The first request took about 82 ms
longer. This test excludes the VM and other Kubernetes components.
All eight runs returned identical v2 JSON and protobuf hashes and the
same set of v3 response hashes. A separate live test created, updated
and deleted a CRD, checked both discovery versions after each change,
and ran `kubectl explain` for the custom field and `pod.spec`.

The handler and route tests passed with and without the Go race
detector. Both Zig builds matched direct Go builds byte for byte
at 149,815,561 bytes each. The separate control-plane build also
matched at 118,816,930 bytes. With Zig 0.17.1 and 1 MiB XZ blocks the
node image grew by 4 KiB to 44,524 KiB. The control-plane image stayed
at 8,496 KiB. All six installed command paths resolved to the verified
executable after extraction. The published guest predates this change.

### Earlier six-command build

The local ARM64 macOS six-command build served a temporary, empty
Kine store over a Unix socket. A Go heap profile after discovery
attributed about 15.5 MiB of live allocations to InstallV2. The
temporary socket used a different path from the guest. The profile
includes the ordinary storage clients and is only a diagnostic.

The ARM64 v1.36.6 builder applies `Multi.v2_routes` and `Multi.v2_handler`
to both the six-command executable and the control-plane-only build.
The worker-only build keeps the original files. The change lets the
delegate serving `/api/v1` drop its Swagger tree after the first
successful JSON serialization. The cache keeps the bytes and ETag.
Protobuf still uses the upstream conversion of the cached JSON.
The CRD and aggregation delegates keep mutable services and their
original update paths.

On the Kubernetes v1.36.6 `api/openapi-spec/swagger.json` fixture,
Go 1.26.10 retained 16,824 KiB with the original handler and 2,938 KiB
with the compact handler after a JSON request and two garbage collections.
The test holds the mux live and checks the tree using a weak pointer.
The 13.6 MiB difference measures one handler. It excludes the separate
schema parsed by the aggregator and cannot predict whole-VM savings.

`tests/storage.sh` runs the handler and delegate checks on the same
source transformations used by the guest build. Pass `-v -run '^TestV2'`
to see the wire, retry, retention and delegate checks. The tests passed
with and without the Go race detector.

The Bend builder matched direct Go builds byte for byte and restored
all seven upstream files after each build. Both shared executables
remained 147,587,337 bytes. The control-plane-only executable remained
118,816,930 bytes. The new hashes are pinned in `Multi.shared_hash`
and `Multi.control_hash`. Older Kubernetes releases and other
architectures keep their existing packaging paths. A guest release
is still required before plain installs receive these changes.

Repacking the same local role inputs with the new Zig 0.17.1
executable and 1 MiB XZ blocks added 4 KiB to the node disk
(44,044 KiB). The control-plane disk stayed at 8,496 KiB. After
extracting both images together, all six command paths matched the
verified executable byte for byte.

## Startup heap in shared commands

Every command in the combined executable used to construct the API
server's etcd logger, including its 448 KiB zap sampling table. Now
the storage factory reads `ETCD_CLIENT_DEBUG` at initialization as
before, and builds one named logger on first client creation with
`sync.OnceValue`. Prometheus registration stays at startup.

Kubeadm dry runs use the fake client. Its private scheme now registers
the API types once, at the beginning of either client constructor.
The exported `AddToScheme` function and the real client scheme are
unchanged. The builder checks both generated source files against their
v1.36.6 digests before changing them and restores both after linking.
Recheck all readers of the private scheme when upgrading client-go.

We built two native macOS ARM64 executables from the seven Kubernetes
commands with Go 1.26.10, cgo, and the same translation and OpenAPI
adaptations. Only the logger and fake client changes differed.
A probe at the start of main ran two collections and wrote a Go heap
profile before dispatch. We ran four pairs in AB BA AB BA order with
`GOMAXPROCS=1 GOGC=50 GOMEMLIMIT=600MiB GODEBUG=inittrace=1,memprofilerate=1`.
The table shows medians across the four runs of each executable.

| Per process | Previous | Deferred |
| --- | ---: | ---: |
| Bytes allocated during package initialization | 15,216,476 | 14,244,584 |
| Retained heap after collection, KiB | 6,876.6 | 6,261.9 |

These figures exclude kube-router and command execution. A process using
either facility pays its cost on first use. Neither figure measures the
physical footprint of a running VM. The Linux ARM64 combined executable
including kube-router stayed at 136,904,969 bytes with both supported
Zig versions.

Run `tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz -run '^TestVK8S(ConcurrentFakeClients|EtcdLogger)$'`
to exercise concurrent first use in fresh test processes. The full
suite also runs upstream fake client tests and storage tests against Kine.

## Idle kubelet volume scans on ARM64

Keep the upstream 100 ms volume checks. In a local v1.36.6 experiment
against b013513, the desired state populator and reconciler each scanned
once per second after five seconds of startup. A new attach, mount or
unmount wait woke both loops and restored 100 ms scans through two
seconds after the last wait ended. A simulated clock confirmed 60 idle
scans per minute per loop instead of 600.

Two fresh local guests used the same Zig 0.17.1 build settings, a
host PID observer pod and a 120 second window starting around guest
uptime 115 seconds. Each guest ran alone. The following counts are
deltas over that window except for the compressed image size.

| Metric | b013513 | Slower idle checks |
| --- | ---: | ---: |
| Host VMM CPU time, seconds | 3.69 | 3.69 |
| Kubelet user and system ticks | 51 | 39 |
| Kine user and system ticks | 14 | 42 |
| Guest interrupts | 76,642 | 69,748 |
| Guest context switches | 94,375 | 86,293 |
| Node image, bytes | 37,683,200 | 37,687,296 |

Both guests passed readiness, DNS, OpenAPI v2 and `kubectl explain
pod.spec`. Two successive pods on each mounted a ConfigMap, Secret,
hostPath and writable emptyDir and were deleted. A separate test with
one complete node status report mounted all 20 volumes after idle.
With one Go scheduler thread, the upstream 10 and 20 pod timeout cases
in `TestWaitForAllPodsUnmount` timed out during attach on both stock
and adapted Kubernetes. Each simulated status update listed one volume
and replaced the previous set.

A single pair cannot separate variation in other processes from the
effect on kubelet. The observed drop in interrupts did not reduce total
VM CPU time. Background updates without a waiting caller could also
take up to 900 ms longer per loop. These local runs with an observer
pod do not count toward the production footprint target.

## Fake client initialization in the separate control-plane build

Two v1.36.6 test helpers have ordinary Go filenames. They pull in
`k8s.io/client-go/kubernetes/fake`, which registers a second type
scheme at process startup. The Bend builder sets aside the admission
policy helper `generic/policy_test_context.go` and the scheduler helper
`queue/testing.go` while compiling the control plane. It restores both
before reusing the source tree. Kubeadm still needs its fake client
for dry runs.

With the Linux ARM64 release tags, the four upstream command packages
together went from 2,618 dependencies including themselves to 2,559.
The fake client initialization functions disappeared from the combined
binary. The dependency check in `tests/storage.sh` requires the real
client scheme and rejects the fake typed and dynamic clients.

To gauge initialization cost we traced the same fake package in five
fresh native macOS ARM64 kubeadm processes, using Go 1.26.10 and
`GOMAXPROCS=1 GODEBUG=inittrace=1 kubeadm version -o short` with
the node overlay. Each trace attributed 517,040 bytes in 2,642
allocations to that package. This measures startup allocations in a
separate command. The impact on resident guest memory remains unknown.

The Bend build and an independent Go invocation using the same cache
produced SHA-256
`35e510835cccdc4cd9bb102a445dfb84805e1a279404f07018fc9ce6bd4dd099`.
The executable stayed at 118,816,930 bytes and the XZ control-plane
disk stayed at 27,864 KiB. We verified the extracted files and links
and compared all four restored Go files with the pinned archive.

## Node CLI dependencies on ARM64

The following measurements cover the worker-only build. The shared
executable includes kubectl and must keep the full CLI package.

Kubeadm uses the generic CLI printers. The same Go package includes
resource and filename flags that import the resource builder and
Kustomize. The v1.36.6 ARM64 node build uses a Go overlay to exclude
`builder_flags.go`, `builder_flags_fake.go` and `filename_flags.go`
from `k8s.io/cli-runtime/pkg/genericclioptions`. The overlay leaves the
source files intact. The control-plane build retains the complete CLI
package for kubectl. Both node commands and the worker join path stay
on the node disk.

For Linux ARM64 with the release tags and cgo enabled, `go list -deps`
for kubeadm went from 1,000 to 912 packages. With Go 1.26.10 and Zig
0.17.1 the build without the overlay reproduced the previous node
executable hash. The combined executable shrank from 101,843,209 to
95,617,289 bytes. Both supported Zig versions produced the new size.
For each compiler the Bend build matched a direct Go build using the
same object cache. We also ran the versioned role packer with each
cached executable, compared the extracted kubelet byte for byte
and checked that kubeadm linked to kubelet.

We replaced only the combined executable in the [NetworkPolicy
candidate](#networkpolicy-controller-on-arm64) and packed the node
disk with 1 MiB XZ blocks. All files and links matched on extraction.
The table compares the resulting file lengths with the published
guest. It includes the [route build](#api-server-route-memory) and
the guest root from [7012966](#arm64-release-candidate-at-7012966).

| Disk | Published KiB | Local KiB |
| --- | ---: | ---: |
| Node | 98,056 | 35,236 |
| Control plane | 74,084 | 27,864 |
| Guest root | 11,676 | 8,576 |
| Total | 183,816 | 71,676 |

These three files are 61.0% smaller. The overlay alone saved 1,480
KiB on the node disk. The comparison excludes the kernel, initramfs,
host binaries, libraries, shared layers and cluster data. The local
combination has yet to boot. Its effect on kubelet memory is unknown.

Run `tests/node_multicall.sh KUBERNETES_SOURCE.tgz` with Go 1.26.10.
It checks both dependency graphs and runs upstream kubeadm's
`TestConfigImagesListOutput` for text, JSON, YAML, Go templates and
JSONPath.

## Shared API server table printers on ARM64

Kubernetes v1.36.6 has 63 storage call sites that each build a fresh
table generator with the same set of printers for `kubectl get`.
The Bend builder checks the two upstream printer files against their
SHA-256 pins before adapting them. In the combined and control-plane
builds, the first empty generator registers the defaults once. Other
empty generators share those immutable entries. Extensions stay in a
private map and duplicate registrations still fail. Custom handlers and
generators that already have entries use the original registration path.

Wide responses now copy their column definitions so a caller cannot
change a later response. This costs one slice allocation for a wide
table with headers. Narrow responses already copy the visible columns.

On macOS ARM64, four pairs of local API servers ran against fresh
SQLite stores through Kine. The order alternated between pairs.
Both builds used Go 1.26.10, GOMAXPROCS 1, GOGC 60 and a 240 MiB
soft limit. We requested a heap profile with garbage collection
before reading `go_memstats_heap_alloc_bytes`. These means describe
the API server process only.

| Live Go heap | Separate defaults | Shared defaults | Saved |
| --- | ---: | ---: | ---: |
| After readiness | 48.31 MiB | 45.67 MiB | 2.63 MiB |
| After discovery | 69.86 MiB | 67.67 MiB | 2.19 MiB |

Savings use unrounded samples. All eight runs returned identical
table columns for pods, services, nodes and namespaces, identical
OpenAPI v2 JSON and protobuf hashes and matching hashes for all
47 OpenAPI v3 documents. With Zig 0.17.1 the XZ node disk grew by
4 KiB to 44,516 KiB. The control-plane disk stayed at 8,496 KiB.

Run `tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz -run '^TestVK8SPrinter' -bench '^BenchmarkVK8SPrinterRegistration$' -benchtime=25x`
to check registration, concurrency, column isolation and custom printers.
The benchmark constructs 63 generators per iteration. After the shared
defaults were initialized, allocation fell from 2,863,224 to 4,032
bytes per iteration. The number of active resources in a running API
server depends on its configuration.

## API server route memory

### Share identical query parameter descriptions

The [v1.36.6 installer](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/apiserver/pkg/endpoints/installer.go)
registers many routes with the same list options and pretty-print
parameter. The ARM64 build shares these read-only parameter objects
within one service when the name, description and data type all match.
The lookup table lives only during registration. Each route keeps its
own parameter list and exclusions. Calls to the exported
`AddObjectParams` still create independent mutable objects.

We compared native macOS ARM64 builds of `cmd/kube-apiserver` from the
generated source tree, changing only the installer. Four starts per
build used a fresh Kine database, the watch cache off, one Go worker,
`GOGC=60`, a 240 MiB Go memory limit and a 64 KiB heap profiling rate.
We reversed the order in two pairs. Median allocated Go heap after
forced garbage collection was as follows.

| Point in the run | Before, MiB | After, MiB |
| --- | ---: | ---: |
| Ready | 36.45 | 34.42 |
| After v2 and all v3 JSON requests | 53.26 | 52.22 |
| After all v3 protobuf requests | 55.11 | 53.91 |

Both v2 encodings and all 47 v3 documents in JSON and protobuf matched
the reference hashes in every run. Table columns for pods, services,
nodes and namespaces also matched. With Zig 0.17.1 and 1 MiB XZ blocks,
the ARM64 node image grew by 4 KiB, from 35,459,072 to 35,463,168 bytes.
We checked the packed executable against the build output byte for
byte. The effect on physical memory in a running VM is unknown.

### Defer registration stack formatting

The [v1.36.6 path recorder](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/apiserver/pkg/server/mux/pathrecorder.go#L107-L113)
stores a formatted stack for each registered path to diagnose duplicate
registrations. The ARM64 control-plane builder checks the source hash
and changes this private map to hold return addresses. A duplicate
formats both stacks with `runtime.CallersFrames`. The report retains
function names, files and line numbers, including inlined calls.
It omits the goroutine header, argument values and instruction offsets.
Unregister still removes the old trace. Request dispatch is unchanged.

On macOS ARM64 with Go 1.26.10 and one Go execution slot, five runs
of 1,000 registrations each gave median trace capture times of
1,805 ns before and 265 ns after. Allocation fell from 1,664 to
32 bytes per call in this shallow benchmark. Both costs depend on
call depth. The race detector passed the upstream mux tests and a
duplicate report test with more than 80 frames. Run
`tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz -run '^TestVK8SRegistrationTrace$' -bench '^BenchmarkVK8SRegistrationTrace$' -benchtime=1000x`.

We compared native API servers with and without this change using
the [full read sequence](#native-api-server-after-full-reads) above.
Mean Go heap at readiness fell from 39.61 to 38.26 MiB. After the
v3 JSON reads it fell from 56.65 to 55.52 MiB, and after protobuf
from 58.14 to 57.88 MiB. The protobuf ranges overlapped. All eight
runs matched on v2 and v3 response hashes and table columns. Both
Linux ARM64 toolchains still produced 132,776,201-byte executables.
With Zig 0.17.1 the XZ node image grew by 4 KiB to 35,450,880 bytes.
These trials do not measure host memory or idle CPU in a VM.

### Defer route regular expressions

The [v1.36.6 API server](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/apiserver/pkg/server/handler.go)
uses go-restful's CurlyRouter. It matches requests using path tokens.
Upstream also keeps a compiled regular expression for each registered
route. The pinned go-restful template generator quotes literal text
and supplies fixed capture groups for plain parameters. Only a colon
can introduce a custom pattern. For paths without a colon, the ARM64
adapter delays compilation when the generated expression is valid
UTF-8 and at most 512 bytes. All other paths still compile during
registration, so invalid custom expressions fail as before.

RouterJSR311 and method discovery for OPTIONS and CORS can request
a compiled expression. The first call compiles it under `sync.Once`
and subsequent calls reuse it. These calls can reduce the savings.

We used the pinned source tree's `api/openapi-spec/swagger.json` to
model relative paths. For each operation we removed the first three
segments under `/apis` and the first two elsewhere, skipping paths
with fewer segments or no remaining segment. The table shows medians
across five trials on macOS ARM64 with Go 1.26.10, GOMAXPROCS 1,
GOGC 50 and a 240 MiB Go memory limit. Each trial timed 100 sets of 1,096 expressions.

| Metric per set of expressions | Upstream | Deferred |
| --- | ---: | ---: |
| Retained Go heap after collection, bytes | 6,606,768 | 259,480 |
| Time, ms | 5.596 | 0.189 |
| Allocated bytes | 13,493,827 | 360,448 |
| Allocations | 142,349 | 5,730 |

This saves 6.05 MiB of heap in the fixture before regexp use.
A live API server can register a different set of routes. The test
excludes handlers and request traffic and gives no production
footprint estimate.

A second build from a fresh source tree with the same Go object
cache produced the same 118,816,930-byte ARM64 executable, SHA-256
`dc41d4c29acbdc6ac2380c4663166efdac51734c08678c977218dabefbd16ed7`.
The builder restored the original route and storage factory sources
before worker compilation. The XZ control-plane disk stayed at
27,864 KiB compared with 4a3b9c7.
All extracted files and links matched the staged input. This candidate
has yet to boot in a VM.

Run `tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz -race -v`
for both routers, parameter extraction, method discovery, concurrent
first use and invalid patterns. For the comparison, copy
`tests/routes/routes_test.go` into the vendored go-restful package
in each tree. Set `VK8S_SWAGGER` to the absolute path of the spec and
run `go test -mod=vendor -trimpath -run '^TestVK8SRouteHeap$' -bench '^BenchmarkVK8SRegistration$' -benchtime=100x -count=5 -v github.com/emicklei/go-restful/v3`.

## Sharing the API server connection to Kine

The [v1.36.6 storage factory](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/apiserver/pkg/storage/storagebackend/factory/etcd3.go#L429-L488)
opens an etcd client for each resource. With the embedded SQLite
store they all dial the same Unix socket. New ARM64 control-plane
builds share a gRPC connection for that socket. Each resource has
its own context, watcher, lease client and latency wrapper. The
last release closes the connection, including when setup fails.
Resource cleanup can be called more than once.

The connection also supplies the endpoint list for database size
monitoring and the [watch progress capability check](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/apiserver/pkg/storage/etcd3/store.go#L206-L208).
Compaction and health probes retain their own connections. Any
different endpoint, TLS credentials, egress selector or custom
tracer provider keeps upstream per-resource clients. A transport
interruption can now affect all local resources at once. The shared
connection does not change the on-disk database or the Kubernetes
client credentials used by controllers.

We ran five alternating pairs of native Go 1.26.10 tests on macOS
ARM64. Each used a fresh test process, one SQLite-only Kine process,
a private Unix socket and 96 client views. We selected the original
or shared path before redirecting the dial to the private socket.
Each client read a distinct key. The table shows median changes in
the client process between two forced collections, before and after
the reads with all clients still open.

| Metric | Separate | Shared |
| --- | ---: | ---: |
| Client factory dials | 96 | 1 |
| Additional goroutines | 576 | 6 |
| Additional allocated heap, bytes | 9,040,584 | 496,296 |

This saved 8.15 MiB in this client test. The test excludes Kine
memory and the rest of the API server. It gives no whole-cluster
footprint estimate. Each test then started two watches on the same
key, closed one and verified delivery to the other. Embedded etcd
tests also exercised concurrent store creation and teardown, dial
and initialization failures, a lease-backed transaction, watch
progress detection and final connection closure.

A restart test opens four watches on the shared connection, writes
one value and waits for all four deliveries. It kills the test Kine
process, reopens the same database and checks the value and revision.
All four original watches received the next write at the new revision
without creating another etcd client. This test passed under the Go
race detector in the API server storage package.

Two ARM64 builds produced the same 118,816,930-byte executable,
SHA-256 `0f49b99fba42c08d0329b4603ab1baf972ab344f15a87e95c935b276d4b11fa9`.
Keeping Kine and etcdctl from the 7012966 candidate, the XZ control
plane disk changed from 27,868 to 27,860 KiB. All files and command
links matched the staged input after extraction. This disk has not
been published or booted in a VM.

To reproduce, run `tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz -v`
with the two pinned source archives. Use separate invocations with
`-run '^TestVK8SKine$/^separate$'` and `-run '^TestVK8SKine$/^shared$'`
for independent heap measurements.

## NetworkPolicy controller on ARM64

The v1.36.6 ARM64 builder recognizes kube-router v2.12.0 by SHA-256
both as shipped and after `llvm-strip`. It leaves other inputs,
including symlinks, alone.
Bend verifies the upstream archive and command source before adapting
`pkg/cmd/kube-router.go` in a private build directory. Go 1.27.5 builds
the standalone Linux executable for independent roles. The packer checks its digest on every use, including
cache hits. See [the pins and line selections](../../src/guest/firewall.bend).

vk8s already disables routing, service proxying, load balancing and CNI
in kube-router. The adapted command rejects configurations that request
those features. Cleanup covers only NetworkPolicy rules. The controller
still looks up the local node directly and watches Pods, Namespaces
and NetworkPolicies. It drops the unused Node, Service and EndpointSlice
watches. The upstream controller packages stay unchanged.

### Sharing the Kubernetes executable with kube-router

For a complete ARM64 v1.36.6 build the Bend launcher adds kube-router
as the eighth command. The controller still has its own process,
credentials and startup gate. It initializes its own pflag set before
installing options because Kubernetes already registered `--version`.
Only the recognized stock input is replaced by a link to `kubelet`.
A custom executable keeps its original path and contents.

The combined build uses Go 1.26.10, Kubernetes' vendored client-go 1.36
release line and its netlink dependency. Standalone kube-router uses
Go 1.27.5 and client-go v0.37.2. The builder adds only the required
kube-router packages to the vendor list, omitting a YAML decoder used
by the routing controller. The additional go-iptables v0.8.0 and
go-version v1.9.0 archives matched the module hashes in kube-router's
go.sum. Bend pins the ZIP file hashes and checks the final Linux binary
for each supported compiler.

| ARM64 files, bytes | Separate kube-router | Combined |
| --- | ---: | ---: |
| Kubernetes executable | 136,118,537 | 136,904,969 |
| Additional kube-router executable | 30,867,616 | 0 |
| Node disk with 1 MiB XZ blocks | 43,257,856 | 37,683,200 |

The Zig 0.17.1 node image saves 5.32 MiB (12.9%) against the previous
local build. The published guest has separate Kubernetes executables.
These measurements do not update the production baseline.

A macOS ARM64 compatibility boot used the new node disk, the existing
guest base and Kine disks, and the same diagnostic host as the previous
inlining experiment. The policy controller synced at 15.5 seconds and
PID 1 opened the pod traffic gate. CoreDNS and kube-proxy were ready
with zero restarts. The OpenAPI v2 request, `kubectl explain pod.spec`,
cluster DNS and all 27 checks in `tests/netpol_e2e.sh` passed on one
node. This covers denial, selective allow and Service traffic. There
was no cross-node test.

One boot of each build provided the following guest samples. A hostPID
observer pod read `/proc/meminfo` and process status at about 155 seconds
of guest uptime, before the traffic tests. The balloon held 1,009,516 KiB
in both samples. File-backed mappings can be shared across processes,
so summing process RSS would count the same pages multiple times.

| Guest memory, KiB | Separate kube-router | Combined |
| --- | ---: | ---: |
| MemTotal minus MemFree and Balloon | 524,652 | 505,792 |
| Cached | 197,948 | 176,312 |
| AnonPages | 256,508 | 262,464 |
| kube-router RssAnon | 7,604 | 16,496 |

The additional Go packages increased kube-router's anonymous memory.
The lower file cache more than offset that cost in this sample. The
18.4 MiB difference in guest memory is a diagnostic observation. Repeat
production runs are needed to measure the effect on host memory and CPU.

### Earlier standalone firewall build

Replacing just kube-router in the 7012966 candidate reduced its executable
from 71,821,760 to 30,867,616 bytes. The XZ node disk went from 42,252 to
36,716 KiB (13.1% smaller). The three default SquashFS disks together
occupy 73,160 KiB. These are unpublished image sizes. A fresh single-node
ARM64 boot passed `tests/netpol_e2e.sh`, including deny-all, selective
allow and Service traffic. This test measures neither CPU nor memory.

## ARM64 release candidate at 7012966

The locally staged v1.36.6-e0c05fea guest uses the paired controller
process, combined kubelet and kubeadm, shared CNI executable, combined
containerd and ctr, and SQLite-only Kine with indexed point reads.
The builder selected XZ for the base and 1 MiB XZ blocks for the roles
with the pinned Alpine kernel, Go 1.26.10 and Zig 0.17.1.

We verified the published and staged archive hashes and read the
unpacked file lengths for the three SquashFS disks used by a default
standalone VM. All sizes below are KiB.

| Disk | Published v1.36.6-0c159773 | Staged v1.36.6-e0c05fea |
| --- | ---: | ---: |
| Node | 98,056 | 42,252 |
| Control plane | 74,084 | 27,868 |
| Guest root | 11,676 | 8,576 |
| Total | 183,816 | 78,696 |

These three files shrank by 57.2%. The comparison excludes the kernel,
initramfs, data disk, shared layer store, host binaries and libraries.

On macOS ARM64, `tests/guest_upgrade.sh` used the signed host from the
[production run](production-footprint.md#larger-zstd-blocks-for-large-layers)
to create a fresh cluster. The candidate then used `create one --upgrade`
and a local mirror of its pinned archives. It read and updated the
original ConfigMap. After a second upgrade with the previous binary,
the published guest returned the same UID and updated value and accepted
a delete. All three boots passed node readiness, API readiness, CoreDNS
rollout and Kubernetes version checks. Cleanup left no test processes.

The Linux ARM64 host was cross-compiled on macOS and inspected for
dynamic dependencies. Linux runtime, cross-version upgrades and full
release qualification remain unverified. These staged files have not
changed the [published footprint](production-footprint.md).

## Shared controller process on ARM64

In new v1.36.6 ARM64 role builds, PID 1 starts the controller manager
and scheduler together by default on a standalone VM. The API server
still starts first. Kubelet keeps its own process. Six command names
remain available, including the two separate controller entry points.

The packer places `vk8s-paired-v1` on the control-plane disk only after
verifying the multicall executable. PID 1 checks its contents and both
resolved argument lists. The commands must be adjacent, use the expected
paths and match the standalone defaults exactly. An older guest ignores
the marker. A new guest with an older disk, classic mode or different
controller or scheduler arguments keeps the original startup plan.
A change to API server arguments alone leaves pairing available.

Bend generates the Go adapter in `src/guest/controller_entry.bend`.
Each component uses its own upstream option parser, kubeconfig, clients
and informers. The adapter sets up the process-wide feature registry,
logging and signal handling once, then runs the upstream loops concurrently.
They share a Go heap with a 384 MiB soft limit, the sum of the previous
limits. The two HTTPS listeners keep ports 10257 and 10259. Process-wide
metrics and diagnostics can include both components. Both write to
`share/logs/kube-controller-manager.log`.

The pair is one supervised service. An unexpected return from either
loop ends the process so PID 1 can restart both. Idle wake and certificate
rotation also restart both. On a paired restart, PID 1 checks the local
API listener first. If it is unavailable the supervisor moves the pair
to the next tick and continues starting other due services. Normal idle
ticks have no new probes.

The API server needs a separate lifetime under the current sleep protocol.
`Plan.idle_sleep` stops the controller manager before pausing nodes.
`Plan.idle_wake` kills the stopped process so a fresh node lifecycle
controller gives kubelets time to renew stale leases. Putting the API
server in that process would kill open watches and require restarting
the API on every such wake. Sharing a PID would first require a way to
stop and recreate the controller loops independently.

There are two more constraints in upstream v1.36.6.

* The [scheduler's pod informer](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/pkg/scheduler/scheduler.go#L655-L664)
  excludes Succeeded and Failed pods. The [controller manager](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/cmd/kube-controller-manager/app/controllermanager.go#L532-L563)
  sets up its own client, transform and randomized resync interval.
  Using the scheduler factory for both would hide terminal pods from
  controllers. A replacement must preserve each consumer's visibility,
  permissions, resync and event delivery.
* [Controller manager startup](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/cmd/kube-controller-manager/app/controllermanager.go#L199-L224)
  registers its configuration by name. That function does not remove
  the registration on return. A second call in the same process would
  hit the [duplicate registration error](https://github.com/kubernetes/kubernetes/blob/1b2171b110bb2a2542e1322035c6583ec86eb976/staging/src/k8s.io/component-base/configz/configz.go#L86-L105).
  Cancelling a context and calling Run again is insufficient. An
  integrated process would need to separate one-time setup from the
  controller lifetime and keep the API serving during lease renewal.

A fresh ARM64 guest on macOS ran both listeners in one PID. A hibernation
and resume produced one new shared PID. Certificate rotation produced
another. The API server took about a minute to drain during rotation.
The pair restarted once, one second after the API server restarted.
A fresh deployment rolled out after each operation. The guest also
passed pod IPv4 and DNS, watch replay and a 300-ConfigMap workload.
Another boot with `--v=2` in scheduler extraArgs started separate PIDs
and wrote a scheduler log. That boot also passed the workload checks.
Before the CNI change the clean Zig 0.17.1 build produced a 27,868 KiB control-plane disk
and a 49,368 KiB node disk. These images are local release candidates.

### Isolating the process change

We booted the same local build twice on macOS ARM64, first with the
marker omitted, then with the marker present. Both control-plane disks
used 27,868 KiB. Each boot used the signed d6e2366 host, a fresh home
and `vk8s create one` with the local guest directory. No CPU, RAM,
sleep or Go settings were supplied. The published guest still has
separate binaries. These trials isolate the change within the new build
and stay outside the [production results](production-footprint.md).

After CoreDNS rollout we waited two minutes and then measured ten
awake minutes. We read guest PSS after the host sample, summing
the two processes in the first boot. The two processes used a total
of 115,410 KiB and the paired process used 88,046 KiB, a 23.7% drop.

| Measurement | Separate | Shared |
| --- | ---: | ---: |
| Controller manager and scheduler PSS, MiB | 112.7 | 86.0 |
| Of which anonymous, MiB | 60.8 | 46.3 |
| Of which file-backed, MiB | 51.9 | 39.7 |
| Host physical footprint, MiB | 961 | 944 |
| Host CPU, % of one core | 6.668 | 6.618 |

The host difference includes variation between boots. The API server
alone had 11.6 MiB more file-backed PSS in the second run, partly
offsetting the pair's savings. A single pair cannot establish a change
in idle CPU. Both boots passed readiness, new pod IPv4 and DNS, watch
replay and a 300-ConfigMap workload.

The 300 creates took 0.945 s with separate processes and 3.259 s with
the pair. We repeated the workload four times per fresh VM in reverse
order, starting two minutes after rollout. Shared batches took 2.756,
0.919, 2.705 and 0.854 s. Separate batches took 2.994, 0.763, 2.196 and
0.793 s. Both alternated between slow and fast batches. This leaves the
write latency effect uncertain. Before those repeat workloads, the pair
used 84.7 MiB PSS versus 111.8 MiB for separate services.

## Sharing the CNI plugins

The ARM64 v1.36.6 node build checks each v1.9.1 plugin name against
the SHA-256 of its original and stripped binaries. It checks all four
plugins, directory contents and supported Zig version before replacing
any plugin. A custom build, extra entry, symlink or missing plugin keeps
the original directory. Flannel can still install its own plugin later.

Older build caches contain the original network binaries. Repacking
one such cache with the same Kubernetes binary and XZ settings reduced
`node.img` from 78,088 to 44,512 KiB (43%). The result matched the
compact node image byte for byte. Fresh builds that already recognized
the stripped inputs get no additional savings. These sizes describe
the role disk alone, before installation.

`src/guest/cni.bend` defines the inputs, Go entry points, launcher
and build flags. `host/multicall.bend` fetches the pinned
`containernetworking/plugins` archive, checks its SHA-256, writes fresh
packages inside the extracted tree and runs Go 1.26.10 with the vendored
dependencies. Each invocation selects an upstream entry point by its
command name. The binary includes the bridge plugin's thread lock
during initialization. Each plugin call still has its own process.

The packer verifies the executable digest on both fresh builds and
cache hits. It writes one executable named `bridge`, three relative
links and the marker `cni/vk8s-shared-v1`. The image verifier checks
nested link targets. On a marked disk both guest startup plans preserve
the links when copying to writable tmpfs. With older disks the copy
still follows links.

The executable payload falls from 12,719,680 to 4,063,394 bytes.
With just the CNI directory and the ARM64 XZ 1 MiB block settings,
the SquashFS image falls from 3,448 to 1,072 KiB. A fresh Zig 0.17.1
build of the full node disk fell by the same 2,376 KiB, from 49,368
to 46,992 KiB. The two clean plugin builds matched byte for byte.

A compatibility boot paired the new guest and node disk with the earlier
local control-plane disk on macOS ARM64. Two successive pods requested
the same TCP host port (31877), received distinct IPv4 addresses and
resolved the Kubernetes service. A read-only mount of /opt/cni/bin
showed the three relative links and the separate Flannel binary. All
four commands answered CNI_COMMAND=VERSION and printed the matching
plugin name and v1.9.1 when invoked without a command. This test
covered host port allocation and reuse. It did not send traffic to the port.

The size measurements cover files. Guest page cache, tmpfs metadata and host memory reclamation
also affect the physical footprint. The plugins exit after each request,
so combining them does not remove any idle Go runtimes.

## Local ARM64 installer check

On December 15 we packaged all six role disks in a private release
directory and verified the twelve archive checksums. Using its generated
manifest, we ran the Bend installer from a local mirror in an empty
directory. The standalone role with the image cache selected just the
node and control-plane disks. The installed files matched their inputs
and the sparse data template passed `e2fsck -fn`.

| Files | Allocated KiB on APFS |
| --- | ---: |
| Kernel and initramfs | 10,992 |
| Base and sparse data template | 9,620 |
| Node and control plane | 53,008 |
| OpenSSL host libraries | 2,784 |
| Total | 76,404 |

This checks packaging only. The [published guest](production-footprint.md)
used 202,244 KiB for assets. The difference combines the guest changes
since publication. Both asset totals exclude the host executable, image
layers and writable cluster state.

### Installing the template on demand

The staged ARM64 release `v1.36.6-ff3b5c64` keeps the verified
`data.img.tgz` in the asset cache. Only creation of a writable disk
expands the archive. The host checks a private copy against the compiled
SHA-256 before extraction and links the finished sparse file into place.
The two published releases and local builds keep their raw template
layout so older binaries can still use their caches.

On this Mac, extracting the 16 GiB sparse template in isolation raised
the system-wide file-backed page count by about 1 GiB. Removing the
file reversed the increase. This is reclaimable cache. We exclude it
from the process memory comparison. A cluster still needs its writable
disk. An upgrade reuses that disk and now skips extraction altogether.

A fresh install from a private mirror passed all 13 release checksums.
The cached archive occupied 16 KiB on APFS, down from 592 KiB for
the raw template. The selected assets occupied 75,828 KiB in total.
The cluster booted with a 16 GiB sparse writable disk, passed node,
CoreDNS and API readiness checks and created and deleted a ConfigMap.

`tests/guest_upgrade.sh` then booted the published ARM64 guest
`v1.36.6-0c159773`, upgraded to the staged guest and rolled back.
Each boot passed readiness at Kubernetes v1.36.6. We checked each new
VMM process for the expected read-only base, node and control-plane
paths. The node disk changed from 100,409,344 to 45,580,288 bytes
and back. The ConfigMap retained its UID across both transitions.
The old guest read the update made by the staged guest and accepted
a delete. This checks packaging compatibility at one Kubernetes
version. Production footprint figures still use the published guest.

## Sharing containerd and ctr

The ARM64 v1.36.6 node packer combines the two v2.2.3 commands only
when both inputs are regular files with the pinned SHA-256 digests and
the builder uses Zig 0.14.1 or 0.17.1. A custom command, missing input
or existing symlink keeps both original entries. The shim remains a
separate executable. Its long-lived processes do not need to initialize
the daemon plugins.

Both upstream binaries identify the unmodified containerd revision
`77c84241c7cbdd9b4eca2591793e3d4f4317c590`. Bend verifies the source
archive, adapts the two upstream main functions into importable Go
packages and generates the dispatcher. Go 1.26.10 builds the result
using the vendored dependencies, CGO, PIE, immediate symbol binding
and the upstream `urfave_cli_no_docs` build tag. The packer checks the
per-toolchain executable digest even on cache hits. The role disk
contains a relative `ctr` link to `containerd`.

Both commands originally register a process-wide version printer in
their package initializers. Only the daemon prints the Git revision.
The adapter moves each registration to the start of its own CLI
constructor. It checks for exactly one initializer and one construction
site in each of `cmd/containerd/command/main.go` and
`cmd/ctr/app/main.go`. Check these assumptions and the other package
initializers again before updating the source pin.

With Zig 0.17.1 the two input executables total 68,810,865 bytes
and the combined executable occupies 46,793,006 bytes. The full node
image with 1 MiB ARM64 XZ blocks fell from 46,992 KiB at 86d9c3c to
42,252 KiB. Packing just these two commands gave the same 4,740 KiB
saving, from 14,284 to 9,544 KiB with Zig 0.14.1. Independent builds
matched each toolchain's pinned output byte for byte.

A local compatibility boot used the new Zig 0.17.1 node image with
the earlier separate control-plane disk. The node became Ready and
CoreDNS rolled out. Two successive pods used the same host port,
received different IPv4 addresses and resolved the Kubernetes service.
Each pod mounted the guest command and library directories read-only.
Using the guest dynamic loader, both printed the expected version
lines, found `--discard-unpacked-layers` in the import help and read
version 3 from the daemon's default configuration. The runtime socket
was not exposed to the test pods.

```text
containerd github.com/containerd/containerd/v2 v2.2.3 77c84241c7cbdd9b4eca2591793e3d4f4317c590
ctr github.com/containerd/containerd/v2 v2.2.3
```

The daemon and client still run as separate processes. The client
exits after each invocation. These disk figures do not establish a
change in resident memory or CPU.

### Releasing unused runtime pages after startup

The same one-time pass now covers startup files. On a node it includes
the four CNI plugin sources, the pause archive, ctr and kubeadm. The
networking copies in `/opt/cni/bin` stay untouched. On a control plane
it includes kubeadm and kubectl. Classic mode has no running kubelet,
so its service list can contain only symlinks for Kubernetes. PID 1
adds the regular file `kubelet` once if the API server is running and
the list lacks that file. This lets the kernel reclaim unused pages of
the shared executable without following links.

The staged ARM64 node disk stores the four plugins in a single
4,063,394-byte file, with three symlinks. Its pause archive occupies
526,336 bytes. These file sizes give no measure of actual reclaim.
The measurements below predate the startup file change.

On VMs with the bundled containerd running, the one-time executable
cache pass at supervisor tick 120 now also hints `runc` and
`containerd-shim-runc-v2`. Containerd starts them outside the PID 1
service list. The existing effect requires a regular file on a read-only
mount and refuses final symlinks. Container nodes skip the pass.

In two disposable ARM64 VMs, a BusyBox pod mounted the guest binary
directory read-only. One shell repeatedly sampled file residency with
`mincore` and a `PROT_NONE` mapping. Starting another shell with
`kubectl exec` between samples can bring `runc` back into memory.

| Start of sampling | runc KiB before → after pass | Shim KiB before → after pass |
| --- | ---: | ---: |
| 22 seconds after boot | 0 → 0 | 7,812 → 5,884 |
| 118 seconds after boot | 11,232 → 0 | 7,812 → 6,396 |

In the first run, `runc` had already dropped from 11,232 KiB to zero
by 112 seconds. In the second run, the combined drop of 12,648 KiB
occurred between 131.64 and 135.64 seconds. Both runs then started a
new pod, resolved the API Service, reached it over HTTPS and served
OpenAPI v2 and v3. Subsequent pod activity reloaded `runc`. These local
guest checks measure file residency only. They do not establish a
sustained reduction in host physical memory.

## Original multicall layout on ARM64

The four Linux executables for kube-apiserver, kube-controller-manager,
kube-scheduler and kubectl total 240.94 MiB in the release inputs.
The combined executable is 113.31 MiB. The role also contains the
original Kine and etcdctl in this comparison. We used the same
`scripts/guest/mksqfs.sh` settings per row and read the files back.
The release executables and the combined build use the same Kubernetes commit,
Go version, build tags and CGO setting. The linker metadata differs.

| Control-plane disk, KiB | Separate files | One file and three links | Saved |
| --- | ---: | ---: | ---: |
| Zstd, 256 KiB blocks | 74,084 | 42,956 | 42.0% |
| XZ, 1 MiB blocks, ARM64 filter | 54,032 | 31,644 | 41.4% |

The Zstd control matches the allocated size of the published role.
These savings apply only to that disk. No memory or idle CPU
improvement is established.

### Node disk

The original kubelet and kubeadm binaries total 118.75 MiB. The
combined executable is 97.13 MiB. We kept the rest of the files from
the [previous XZ node image](production-footprint.md#guest-packaging-for-a-future-release),
including the stripped kube-router and CNI plugins. The original
kubelet and kubeadm in that image matched the release inputs byte for
byte. We packed the node role with 1 MiB XZ blocks and the ARM64 filter.

| Disk, KiB | Separate files | Combined commands | Saved |
| --- | ---: | ---: | ---: |
| Node | 53,684 | 49,368 | 8.0% |
| Node and control plane | 107,716 | 81,012 | 24.8% |

Both Zig versions below produced the same sizes. The two disks exclude
the kernel, base, data, host binary, system layers and cluster state.

## Memory with the published guest and multicall roles

This earlier comparison kept one process per long-running command.

The four long-running Kubernetes commands used **13.4 MiB more** on
average with multicall. Anonymous memory accounted for 13.0 MiB of
that increase. The guest cached 35.9 MiB less overall. The Mac's
physical footprint fell 34 MiB in one pair and rose 9 MiB in the
other. These runs show a disk saving and a process memory cost.
They establish no consistent improvement in host memory or idle CPU.

On macOS ARM64 we ran four fresh clusters sequentially in the order
below. Each used the signed d6e2366 host, its pinned VMM and bare
`vk8s create one`, with isolated homes and service ports. The published
runs downloaded v1.36.6-0c159773. For the two experimental runs only,
we supplied an asset directory with the two role disks rebuilt. We
extracted the published disks, replaced only the six Kubernetes
commands using the pinned Go 1.26.10 and Zig 0.17.1 builds and repacked
with the published Zstd level 19, 256 KiB blocks and fragments. We
verified all other files against the originals after extraction,
including Kine. The role pair went from 172,140 to 135,040 KiB.

Each cluster settled for two minutes after CoreDNS rollout. We measured
CPU across the VMM, image cache, layer service and idle proxy for ten
awake minutes, then summed their physical footprints. After the host
sample we read guest `/proc/meminfo` and used a temporary host-PID pod
to read `/proc/<pid>/smaps_rollup`. Proportional set size (PSS) divides
shared pages among their users. The guest columns overlap with host
memory and with one another.

| Run | Host MiB | CPU, % of one core | Guest Cached MiB | Four commands PSS MiB | Of which anonymous MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| Published 1 | 1,242 | 7.281 | 602.0 | 358.8 | 224.2 |
| Multicall 1 | 1,208 | 7.285 | 565.3 | 379.9 | 238.9 |
| Multicall 2 | 1,234 | 7.150 | 567.0 | 365.8 | 238.4 |
| Published 2 | 1,225 | 7.226 | 602.1 | 360.0 | 227.2 |

| Mean PSS, MiB | Published | Multicall | Change |
| --- | ---: | ---: | ---: |
| kube-apiserver | 193.1 | 184.6 | −8.5 |
| kube-controller-manager | 67.8 | 68.8 | +1.0 |
| kube-scheduler | 33.9 | 43.7 | +9.8 |
| kubelet | 64.6 | 75.7 | +11.2 |
| Total | 359.4 | 372.8 | +13.4 |

Kubeadm and kubectl had exited by sampling time. The kubelet therefore
had no running kubeadm process to share code with. All four boots passed
readiness, pod IPv4 and DNS, watch replay and the 300-ConfigMap workload.
The three system pods showed zero restarts after each idle window.
Repeat the comparison with the next published guest because its
compression, Kine and cache handling also change.

## Reusing SQLite statements on ARM64

The v1.36.6 builder prepares three statements after Kine initializes
the schema. Two handle single-key lookups. The third polls all keys
at the configured batch size. Its fixed `LIKE '%'` lets SQLite reuse
the plan while each call binds a fresh revision. Other patterns and
limits follow the existing query path. Preparation failure falls back
to querying the database directly. The pool can hold a copy of each
statement per connection until close. No rows are cached.

We compared the generated Kine driver at bb77297 with this change
on macOS ARM64 using Go 1.26.10, one Go worker, GOGC 50 and a 128 MiB
Go memory limit. Five pairs alternated execution order. Each process
used one SQLite WAL database with one object and decoded the returned
events on every call. Median times and Go allocations per operation
were as follows.

| Read | Before, µs | Prepared, µs | Before, bytes | Prepared, bytes |
| --- | ---: | ---: | ---: | ---: |
| Empty poll | 21.60 | 5.36 | 2,158 | 1,911 |
| One event | 24.44 | 8.02 | 2,990 | 2,442 |
| Point lookup | 41.08 | 27.93 | 2,552 | 2,527 |
| Lookup before update | 43.01 | 31.06 | 3,208 | 3,184 |

Median process CPU time for 10,000 calls of each kind, including
startup and cleanup, fell from 1.3140 to 0.7459 seconds (43.2%).
Idle Kine normally polls once per second when no events arrive.
This benchmark cannot predict whole-cluster CPU or resident memory.
The published guest still uses the original driver.

The packaged Linux ARM64 Kine executables matched independent builds
byte for byte with Zig 0.17.1 and 0.14.1 respectively. Replacing Kine
in the bb77297 candidate with the 0.17.1 build increased the complete
XZ control-plane disk by 4 KiB, from 27,860 to 27,864 KiB. Extracted
files and command links matched the inputs. This candidate has yet
to boot in a VM.

Run `tests/kine_watch.sh KINE_SOURCE.tgz -bench '^BenchmarkVK8SReads$' -benchmem -benchtime=10000x`
with the same benchmark file in both builds. The tests compare the
prepared poll with the original query across revisions, prefixes and
limits and check reuse after cancellation.

## SQLite writes and connection use on ARM64

The v1.36.6 Kine builder now defers counting rows in the destination
table until it has read the source count and found legacy data.
Previously a fresh database left one connection checked out because
the second `QueryRow` never reached `Scan`. A one-connection pool
then stalled. The regression test checks zero connections in use on
return, migration of the latest value and reopening a populated store.

Fresh stores create four secondary indexes. The unique index on
`(name, prev_revision)` still rejects conflicting writes and covers
binary name scans. The LIKE index stays in place. The deletion index
only holds deleted rows. The compaction index retains the revision
pair and tests the key name in its predicate. No driver query needs a
standalone index on the previous revision. Existing indexes survive
unchanged. An older binary can recreate the omitted indexes on open.

Three pairs of native macOS ARM64 runs used the pinned SQLite driver
from the previous and revised Kine builds. Each wrote four revisions
for 500 keys, including 100 deletions. The benchmark disables automatic
checkpoints on one connection so the WAL records the entire workload.
Production retains automatic checkpoints. Database sizes were measured
after a truncating checkpoint.

| Median per revision | 429a0fe | Revised |
| --- | ---: | ---: |
| WAL bytes | 41,276 | 26,846 |
| Database bytes | 2,296 | 2,183 |
| Elapsed time, µs | 112.46 | 84.48 |

This reduced WAL bytes by 35% and checkpointed database size by 4.9%
in the fixture. The separate 8,000-row indexed point read benchmark
took 32.35 and 33.66 µs per read respectively. These are isolated
driver results. The production cluster footprint remains unmeasured
for this build.

Run `tests/kine_watch.sh /path/to/kine.tgz -bench '^BenchmarkVK8SRevisionWrites$' -benchtime=2000x`.
The Kine and etcdctl snapshot check also passed with the previous
standalone driver on the upgrade and rollback sides.

## SQLite point reads on ARM64

The v1.36.6 ARM64 builder specializes two more verified files in Kine.
SQLite stores the row ID in secondary indexes and Kine's
`id` is the row ID. Fresh stores use an index on
`name COLLATE NOCASE` in place of the explicit `(name,id)` index.
On older stores the new index is added and the old one remains.
Downgrading lets upstream recreate any missing index. A store that
has run both versions therefore pays for one additional index.

Kine uses SQL `LIKE` even for single-key reads. For slash-prefixed
patterns without `%` or `_`, six current and historical query variants
use `GROUP BY +mkv.name`. The unary plus makes it possible to choose
the selective LIKE range instead of walking the binary index in group
order. Distinct case variants still form separate groups. The original
LIKE, revision, start key, deletion, ordering and limit conditions stay
in place. Wildcard queries keep the original SQL. Preparing the strings
once per database avoids allocating an extra SQL string per read.

Five pairs of native macOS ARM64 test processes with Go 1.26.10 and
two Go execution slots alternated order. Each created a fresh SQLite
WAL database with four revisions of 2,000 ConfigMap keys and performed
10,000 single-key reads. Both paths used the same schema. The control
disabled the query rewrite. Process CPU includes startup and fixture
creation. The per-read measurements exclude setup.

| Median | Original SQL | Point lookup |
| --- | ---: | ---: |
| Process CPU, seconds | 4.1305 | 0.6036 |
| Elapsed per read, µs | 398.291 | 47.620 |
| Allocated bytes per read | 3,404 | 3,404 |
| Allocations per read | 69 | 69 |

The 85.4% CPU reduction applies to this isolated workload. The
[production defaults](production-footprint.md) still download an
earlier Kine binary. Database size, write cost, and whole-cluster CPU
with the new index need separate live measurements.

The ARM64 release packer rebuilt the Kine-only input for Zig 0.14.1
and 0.17.1. Each SquashFS image yielded the same executable bytes as
the corresponding independent build. The new binaries occupy
19,935,880 and 19,936,120 bytes respectively.

Run `tests/kine_watch.sh /path/to/kine.tgz -bench '^BenchmarkVK8SPoint$' -benchtime=10000x`.
The race tests reopen an older schema and compare 160 combinations
of current and historical reads, case variants, deletion flags,
start keys, keys-only reads, escaped underscores and wildcard lists.

## Sharing Kine and etcdctl on ARM64

For the stock v1.36.6 ARM64 inputs, the builder links the upstream
etcdctl 3.6.16 command into the SQLite Kine executable. A relative
`etcdctl` link selects `ctlv3.MustStart` by the invoked filename.
The existing commands and archive format work for both SQLite and
embedded etcd. Each invocation still runs in its own process.

Bend checks both input hashes and requires regular files. A missing,
custom or linked etcdctl keeps the separate Kine build. A custom or
linked Kine keeps the supplied files. The paired build pins the Kine
source and entry point, resolves the guest dependencies with Go
1.26.10, then checks the hashes of `go.mod` and `go.sum` before the
read-only build. This moves the store's etcd libraries from 3.6.8
to 3.6.16 and gRPC from 1.80.0 to 1.83.2. An empty module cache
produced the same two hashes. Both Zig 0.14.1 and 0.17.1 builds
matched their executable pins on fresh builds and cache hits.

| ARM64 with Zig 0.17.1 | Separate | Shared |
| --- | ---: | ---: |
| Kine and etcdctl executable bytes | 36,715,354 | 22,675,736 |
| Control-plane disk, KiB | 8,496 | 5,252 |

The XZ comparison used 1 MiB blocks and the same remaining inputs at
`7372f06`. The control-plane disk saved 3,244 KiB (38.2%). This is a
packaging comparison. The production benchmark uses the published guest.

Run `tests/kine_ctl.sh KINE_SOURCE.tgz` for the native compatibility
test. It reads a database created by the previous standalone Kine,
exports a binary value with the shared client, restores into a fresh
store, compacts it and reads it back with the standalone binary.
`tests/kine_watch.sh` exercises both dependency sets. The storage suite
uses the shared build for API server integration.

On December 15, two isolated ARM64 tests used locally built role disks.
Each created a ConfigMap, exported a live open-format snapshot, deleted
the cluster and restored it from that archive. The default SQLite store
and the optional etcd store both preserved the UID and value and allowed
a subsequent delete. Both boots in each test passed API, node and
CoreDNS readiness. The etcd test checked the attached etcd disk too.

## SQLite-only Kine on ARM64

The following builds predate controller pairing.

The v1.36.6 guest runs Kine for its embedded SQLite store. The etcd
profile runs etcd directly. New guest builds with either pinned Zig
version also specialize the Kine executable on the control-plane disk.
The input binary embeds Go 1.26.10, revision
`c56253a9ac18635d00239f7d760dbcdce6bdc9bb` and the nats build tag.

Bend verifies the original executable hash and the source archive.
In a temporary copy of that revision, it replaces the imports in
`pkg/endpoint/init.go` with the SQLite registration. This leaves out
the MySQL, PostgreSQL, NATS and remote drivers and the AWS identity
provider. The SQLite implementation, schema and compaction code
come from the pinned source. Zig links a static musl executable.
The build retains `SQLITE_USE_ALLOCA` and the upstream version flags.

Bend also checks the SHA-256 of `pkg/server/watch.go` before editing the
stream handler. Upstream starts two goroutines as soon as a stream opens.
One checks every 100 ms for explicit progress requests. The other reads
the current revision periodically, even with no subscribers. The generated
handler starts each loop once, on the first explicit progress request or
the first watch with `ProgressNotify`, respectively. Once started, each
loop keeps its upstream callback, interval and stream lifetime. Cancelling
an individual subscription leaves an active loop running until the stream
ends. No cluster setting changes.

| macOS ARM64 builder | Kine bytes | Control plane KiB | Plus node KiB |
| --- | ---: | ---: | ---: |
| Multicall with original Kine | 39,335,312 | 31,644 | 81,012 |
| SQLite only, Zig 0.14.1 | 19,934,696 | 27,868 | 77,236 |
| SQLite only, Zig 0.17.1 | 19,934,904 | 27,864 | 77,232 |

For each compiler the packer reproduced the executable hash from a
separate build. Reading Kine back from the XZ image gave that hash again.
The two disks together use 28.3% less space than the 107,716 KiB pair
with separate executables. These figures exclude all other cluster files.

In an isolated Go test on macOS ARM64, we opened 128 ordinary streams
with one watch each against the idle backend in `tests/kine/watch_test.go`.
Each fresh process settled for 300 ms, ran a GC and then idled for six
seconds. Across four runs per build, the original handler had 514 process
goroutines and made 256 revision checks including startup. The generated
handler had 258 goroutines and made zero checks. The backend had no
database or network traffic. Actual savings depend on how many streams
Kubernetes opens and which notifications it requests.

For a compatibility check on macOS ARM64, we created one cluster
with the published v1.36.6-0c159773 disks. Three sequential
`vk8s create one --upgrade` calls switched the control-plane disk
to the Zig 0.17.1 build, then 0.14.1, then back to the published disk.
Each boot passed readiness and retained the original ConfigMap UID
and contents. After rollback, the API also returned the values written
by each new build. The 0.17.1 run passed 30 pod lists, new pod IPv4
and DNS, watch replay and a 300-ConfigMap workload. These checks cover
one Kubernetes version. They do not measure production footprint.

### Idle broadcast timer experiment on macOS ARM64

We tried parking the 100 ms broadcast loop after it handled the last
explicit progress request. The candidate kept a buffered wake channel
per activated stream. It passed retry, cancellation and burst checks
and the race detector in both Kine builds. The Zig 0.17.1 control-plane
image grew from 5,373,952 to 5,378,048 bytes.

We compared the generated server with and without this change using
the idle backend above. Each of 128 streams received one explicit
request and delivered its response. After one second and a GC, we
measured process CPU over six seconds with one Go execution slot.
Four alternating pairs averaged 16.88 ms with the existing timer and
0.043 ms with the wake channel. Both had 386 goroutines and made 128
revision queries including setup.

To check whether this workload represents vk8s, we traced a local
v1.36.6 API server against a fresh SQLite store. After readiness we
listed and watched seven resource types and repeated pod and Service
lists 20 times. We observed another five seconds before shutdown.

| API server watch cache | Kine streams | Watch creations | Streams receiving explicit progress requests |
| --- | ---: | ---: | ---: |
| Off (standalone SQLite default) | 37 | 45 | 0 |
| On | 59 | 59 | 5 |

The default test never started the timer. We dropped the change.
This local API test excluded the kubelet and controllers. It cannot
establish how often other workloads request progress.

### Filtering SQLite watch batches

Kine used to send every SQL change batch to every subscriber, including
watches on unrelated keys. Each watch had a goroutine filtering the
received batches and another waiting for cancellation. The ARM64
v1.36.6 SQLite build now calls the existing key filter before enqueueing
each batch. Cancellation uses `context.AfterFunc`. The unfiltered
subscription API remains available.

The broadcaster runs the key predicate under its existing lock and
uses a nonblocking send. The callback only checks keys and builds
a private slice of matching events. The lock now covers that work,
so a large batch with many matching watchers can delay other subscribers.
The predicate still checks every subscription. A trailing slash selects
a prefix and other keys match exactly. A slow watch can hold 201
matching batches, the two original 100-batch queues plus the batch
held by the forwarder. Unrelated batches no longer fill the queue.
Polling, revision handling, startup replay and database layout are
unchanged.

On macOS ARM64 we compiled `tests/kine/sqllog_test.go` against the
pinned Kine source and against the generated source. Each fresh process
opened 128 disjoint prefix watches and sent 10,000 single-event batches
round-robin to their input. The test waited for the matching response
before sending the next batch. Ten pairs alternated order with Go
1.26.10 and two Go execution slots. The CPU column includes process
startup and shutdown. The other columns use Go benchmark counters.

| Dispatch path | Process CPU | Time per batch | Allocated bytes per batch |
| --- | ---: | ---: | ---: |
| Filter after enqueue | 323.47 ms | 15,856 ns | 1,024 |
| Filter before enqueue | 27.49 ms | 1,560 ns | 8 |

In four additional fresh processes per build, 128 open subscriptions
after a 150 ms settling period and garbage collection gave 259
goroutines before and 3 after. This test begins at the SQL poller's
output. It excludes SQLite queries, gRPC and the Kubernetes API server.
These are component results, outside the production footprint comparison.

Run the generated version with
`tests/kine_watch.sh /path/to/kine.tgz -bench '^BenchmarkVK8SWatch$' -benchtime=10000x`.
The race tests exercise cancellation, exact and prefix matches, batch
ordering, independent result slices and a slow consumer alongside an
unrelated watch.

The release packer reproduced the Kine bytes built separately with
both supported Zig versions. The complete Zig 0.17.1 control-plane disk
remained 27,868 KiB. For compatibility we booted it locally with the
rebuilt guest and the earlier node disk containing separate binaries.
The API reported zero watch cache initializations. Simultaneous
ConfigMap and Secret watches on the same name each returned only the
expected add, modify and delete events, with increasing revisions.
Writes to a longer name with the same prefix were excluded. The guest
also passed replay from a prior revision, 300 ConfigMap creates, pod
IPv4 and DNS checks. The three system pods showed zero restarts.

## Linux guest checks on macOS ARM64

We used the signed host from d10cfd2 with the published ARM64 guest
files and OpenSSL libraries. Only the control-plane disk changed.
One isolated single-node VM ran at a time. These were functional tests
with local assets, excluded from production footprint measurements.

- A fresh cluster booted the final 31,644 KiB XZ role produced by
  `mksets.sh`. The API reported v1.36.6 and the pinned commit. The node
  and three system pods reached Ready with zero restarts. A new pod
  obtained IPv4 and resolved the Kubernetes service. Readiness, 30 pod
  lists, ConfigMap watch replay and 300 ConfigMap operations passed.
- A separate cluster started on the published release. We created a
  ConfigMap, used `create one --upgrade` to replace the control-plane
  role with the earlier Zstd prototype and repeated the operation to
  restore the published binaries. We checked the VMM disk path and
  API build date after each boot. The ConfigMap UID and contents
  survived both transitions. The prototype passed the same API and
  networking checks. It predates the final build timestamp and package
  name changes. This test kept Kubernetes at v1.36.6 throughout.
- Two more fresh clusters used the combined node and control-plane
  disks. One used Zig 0.14.1 and the other used 0.17.1. In each guest
  we checked both VMM disk paths, the API server commit and kubelet
  version v1.36.6. Bootstrap succeeded, all three system containers
  stayed Ready with zero restarts and the new pod passed IPv4 and
  DNS checks. Both runs passed 30 pod lists, ConfigMap creation and
  watch replay. These single-node tests did not exercise a worker join.

## Building against pinned Kubernetes source

Kubernetes exposes [command constructors](https://github.com/kubernetes/kubernetes/blob/v1.36.6/cmd/kube-apiserver/apiserver.go)
but [does not support importing its internal packages as libraries](https://github.com/kubernetes/kubernetes/blob/v1.36.6/README.md).
[K3s embeds the commands](https://github.com/k3s-io/k3s/blob/main/pkg/executor/embed/embed.go)
using [its own Kubernetes fork](https://github.com/k3s-io/k3s/blob/main/go.mod).
For vk8s the smaller maintenance commitment is to build inside the
upstream tree. The build adapts command entry points, the route
matcher, OpenAPI builders and handlers, translations and the storage
factory in a temporary directory. It restores control-plane changes
before reusing the source tree for the worker. No Kubernetes
Go source is vendored into vk8s.

The packer compiles `host/multicall.bend` for the build machine.
`src/guest/multicall.bend` defines the pins, entry transformations,
command tables and compiler arguments. Bend generates a small Go
`main` for the selected commands so the Go linker can call them
directly. The guest runs that code inside the Kubernetes executable.
It needs no separate launcher process or Bend runtime for dispatch.

Before controller pairing, a clean build with Go 1.26.10 and Zig 0.17.1
on macOS ARM64 reproduced both Linux ARM64 executable hashes from
a491424. The shared entry point changes the control-plane hash.

The guest supervisor already supplies the invoked path in argv[0].
Relative symlinks point at the shared executable. Dispatch by
basename preserves each command's startup, flags, signals and exit path.
The ordinary entry points run with separate Go heaps, clients and caches.
Linux can share clean executable pages for the same inode. All linked
packages still initialize in each process, so extra initialization may
offset those gains. The [matched comparison](#memory-with-the-published-guest-and-multicall-roles)
above measures the net process cost with the published guest.

The node disk keeps kubeadm alongside kubelet so workers can join
without downloading the control plane. Kube-proxy stays in its existing image.
The node build retains cgo for kubelet. Kubeadm now uses the same
dynamic runtime instead of a static binary. The guest supplies libc,
libpthread, libresolv and libdl. Both node builds target glibc 2.17.
Go's internal linker avoids the extra dynamic symbol tables seen with
external linking, which produced a 126.59 MiB executable with Zig 0.17.1.

## Release build and pin updates

`scripts/guest/build.sh` supplies the Kubernetes version and architecture
to the role packer. For ARM64 v1.36.6, the packer checks each cached
executable under `out/guest/sets-v1.36.6/.kube-cache` or builds it from
the source archive at the pinned commit. Go selects the pinned toolchain.
Compilation uses a temporary object cache and the vendored dependencies.
The build marks the adapted source tree dirty and uses the commit time
as the reproducible build date. The packer checks the executable SHA-256
on every use and checks each command link inside the completed image.
A mismatched hash aborts the build. Other targets use the bundle as-is.

Zig 0.14.1 and 0.17.1 each have separate SHA-256 pins for the
complete build in `Multi.shared_hash` and the worker-only build in
`Multi.node_hash`.
Unrecognized Zig versions leave kubelet and kubeadm separate and
retain the original Kine. A different Kine input also passes through
unchanged. Kine has its own source and compiler-specific output hashes
in `src/guest/kine.bend`. The first build needs access to the pinned
source and the dependencies in its Go module files.

To add another version, check the release binaries' source revisions,
Go version, CGO setting and tags with `go version -m`. Update the source
and compiler pins together. Check the upstream entry points and use
the standalone commands below to build and inspect the new executable.
Verify independent builds agree on the SHA-256 before pinning it for a
specific target. Review the controller and scheduler startup code in
that revision for changes to process globals, logging, signal handling
and option defaults. Check separate and shared startup, hibernation,
certificate rotation, fresh scheduling and data retention before publishing.

## Reproduce the role builds

Run `scripts/guest/build.sh` after fetching the inputs. To repeat just
the role packing with an empty build cache on an XZ-capable builder,
use the following commands. The node command link should resolve to
`kubelet` when a pinned Zig version is on PATH.

```sh
out=$(mktemp -d)
ARCH=arm64 VK8S_ROLE_COMPRESSION=xz-1m SQFSTAR_PROCESSORS=1 \
  scripts/guest/mksets.sh out/assets/v1.36.6/bin "$out" v1.36.6
du -k "$out/node.img" "$out/control-plane.img"
unsquashfs -lln "$out/node.img" kubeadm
```

### Standalone control-plane comparison with original Kine

Use Bend 2.0.40, a host C compiler, Go 1.26.10, the normal guest packaging tools and the
v1.36.6 ARM64 inputs from `scripts/guest/fetch-assets.sh`. Start in
the repository root. Allow space for Go's build cache. The standalone build
checks the archive hash before extraction and uses upstream's vendored
dependencies offline. It requires a fresh work directory for each target.
Each directory retains the source, Go cache and command links in `bin/`
for inspection. Remove the temporary tree after the comparison.

```sh
set -eu
d=$(mktemp -d)
rev=1b2171b110bb2a2542e1322035c6583ec86eb976
curl -fsSL "https://codeload.github.com/kubernetes/kubernetes/tar.gz/$rev" -o "$d/src.tgz"
bend host/multicall.bend -o "$d/multicall"
"$d/multicall" build native "$d/src.tgz" "$d/native"
"$d/multicall" build arm64 "$d/src.tgz" "$d/linux"
combined=$d/linux/bin
old=out/assets/v1.36.6/bin
cp "$old/kine" "$old/etcdctl" "$combined/"
export ARCH=arm64 SQFSTAR_PROCESSORS=1
for codec in zstd xz-1m; do
  for variant in original combined; do
    bin=$old
    if [ "$variant" = combined ]; then bin=$combined; fi
    img=$d/$codec-$variant.img
    VK8S_ROLE_COMPRESSION=$codec bash scripts/guest/mksqfs.sh "$img" "$bin" \
      --entries kube-apiserver kube-controller-manager kube-scheduler kubectl kine etcdctl
    du -k "$img"
    unsquashfs -ll "$img" | grep ' -> '
  done
done
```

All four native macOS ARM64 help and version checks passed. The Linux
ARM64 build and both SquashFS images passed offline inspection. The
native check exercises Go initialization and dispatch only.

## Design for selecting and upgrading Kubernetes versions

The current manifests select one release per architecture. The guest
kubeadm templates, values validation, container backend and upgrade
planner also contain literal versions. A new packaging scheme needs
one release catalog to drive all of them.

- Resolve an explicit Kubernetes version or a values file selection
  against a signed catalog. Reject conflicts and unavailable versions
  before creating disks. Bare create selects the tested default.
- Record the resolved patch version, asset release and immutable manifest
  digest per cluster. Existing records already include KUBERNETES and
  ASSETS. Migrate by exact match. Keep the recorded release across
  restart, worker joins and settings changes, even after a CLI update.
- Use the same catalog interface for separate executables and multicall.
  Run the build and runtime tests for each version and architecture.
  When a new upstream entry point changes, the release can keep the
  original binaries for that version.
- Plan explicit upgrades one minor at a time following the
  [upstream skew rules](https://kubernetes.io/releases/version-skew-policy/).
  Preflight API removals, host compatibility and free disk, then fetch
  and verify every required artifact before stopping the cluster.
  Upgrade the control plane before workers.
- Quiesce writes and checkpoint the backing store, certificates, settings
  and persistent data consistently. Keep the previous disks and bundle
  until readiness, DNS, storage and workload checks pass. Record each
  step durably so interruption is recoverable. A failed migration must
  restore matched data and binaries before reopening writes. Never run
  old binaries against storage already migrated by a newer release.

Before shipping, test adjacent versions, CLI replacement, worker joins,
failed downloads, interrupted upgrades, snapshot restore and conformance
on each supported backend. A successful build alone cannot qualify a
version for the catalog.
