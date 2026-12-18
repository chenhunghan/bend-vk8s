# bend-vk8s

vk8s runs Kubernetes clusters in
[bend-vmm](https://github.com/chenhunghan/bend-vmm) microVMs instead of
Docker containers. One binary, `vk8s`, embeds the VMM. It is written in
[Bend](https://bend-lang.com) as a rewrite of
[vCluster](https://github.com/loft-sh/vcluster): its CLI follows
`vcluster … --driver docker` (vind), it reads a `vcluster.yaml`, and its
classic mode syncs a virtual cluster's workloads into a host cluster as
vCluster does. See docs/DESIGN.md for the architecture and docs/STATUS.md
for where it stands against docs/GOAL.md.

vk8s is an independent project, not affiliated with or endorsed by Loft
Labs, Inc., whose name vCluster is. It is Apache-2.0
([License](#license)).

> [!WARNING]
> The December 18 prereleases for [ARM64](https://github.com/chenhunghan/bend-vk8s/releases/tag/v1.36.6-b10d09b0)
> and [Linux AMD64](https://github.com/chenhunghan/bend-vk8s/releases/tag/v1.36.6-e2f454a1)
> are for testing only. During ARM64 VM testing the Mac stalled and later
> panicked during shutdown. [Inter-node socket traffic](docs/ref/macos-socket-stall.md)
> is the likely trigger. Avoid running the
> prerelease on a Mac you rely on. The install commands below still use
> stable releases. [Validation details](docs/STATUS.md#december-18-prereleases).

## How light it is

The measurements below predate these prereleases. The new comparison
is pending a safe Mac test host.

With `vk8s create one` and no flags, macOS arm64 build 82c372d
averaged **1,233 MiB of physical memory, 7.278% of one CPU core and
312.09 MiB of allocated disk**. Across two runs per build on one Mac,
memory fell 6.5%, awake idle CPU fell 16.9% and disk fell 28.9% compared
with release v1.36.6-0c159773. Both used the same downloaded guest assets.
Listing 300 ConfigMaps took about twice as long. See the
[production measurements](docs/ref/production-footprint.md) for all runs
and the effect of the registry cache.

### Earlier comparison with K3s

Measured on one Mac (Apple M5 Pro, macOS 27) on 2026-11-25, against fresh
installs of k3s: one single-node cluster at a time, three passes, medians.
vk8s is release v1.36.6-92057045 in its default VM mode; k3s is
v1.37.2+k3s1 in lima 2.3.0 (a tuned config, and lima's own template) and
v1.37.0+k3s1 in Apple's container runtime. Sleep when idle was turned
off, so every cluster was serving. Method, every pass and each
explanation: [docs/ref/bench-round1.md](docs/ref/bench-round1.md).

| | vk8s | k3s in lima, tuned | k3s in lima, default | k3s in Apple container |
|---|---|---|---|---|
| Idle memory (MiB) | **1189** | 2100 | 3119 | 1476 |
| Memory with an nginx pod (MiB) | **1268** | 2209 | 3434 | 1839 |
| Disk installed, no cluster (MiB) | **276** | 3845 | 3845 | 1387 |
| Disk in all, cluster and pod (MiB) | **900** | 5208 | 7617 | 2453 |
| Disk left after delete (MiB) | **872** | 3845 | 3845 | 1387 |
| Create to working DNS (s) | **33.2** | 61.9 | 38.4 | 34.8 |
| Create to node Ready (s) | 26.7 | 52.9 | **21.9** | 31.2 |
| Idle CPU (% of one core) | 10.1 | **6.7** | 12.8 | 10.8 |
| First nginx pod (s) | 8.6 | **7.5** | 7.9 | 8.9 |
| Same pod again (s) | 0.9 | **0.4** | **0.4** | 0.8 |
| Delete (s) | 1.5 | 0.4 | **0.3** | 0.6 |

In this comparison vk8s used the least memory and disk and was first to a cluster
with working DNS. It trails the best k3s on the last five rows: it runs
the upstream Kubernetes binaries as separate processes (what its
certified conformance covers) where k3s links them into one, its node
waits for the flannel pod, and a delete gives the cluster one second of
grace. After a delete, vk8s keeps its image cache and layer store (two
processes) for the next cluster; `vk8s cache prune` empties the cache.

Not in the table:

- A cluster nobody is using [sleeps](#sleep-when-idle). Over a 24-hour
  run, a sleeping two-node cluster held about 15 MiB of host memory and
  woke in 0.3 to 1.1 s on a request to its API.
- Clusters share image layers through one
  [store](#shared-layer-store) on the host: a second cluster's first pod
  of an image the store holds starts in about 0.4 of the time (measured
  on container nodes).

This is what was measured among these configurations on this Mac. It was
not measured with several nodes, under hours of churn, or on other
machines.

## Install (macOS 15+, Apple Silicon)

```sh
curl -fLo vk8s https://github.com/chenhunghan/bend-vk8s/releases/download/v1.36.6-0c159773/vk8s-darwin-arm64
chmod +x vk8s && sudo mv vk8s /usr/local/bin/
```

Nothing else to install. vk8s loads OpenSSL 3 at run time for every TLS
connection the host makes: the image cache and the shared layer store
reaching the registries, and the Kubernetes client (`vk8s token`,
`vk8s node add`, `vk8s certs rotate`, classic mode). macOS ships no
OpenSSL 3, so the release carries it (docs/ref/macos-tls.md): on first
use vk8s fetches `libssl.3.dylib` and `libcrypto.3.dylib` with the guest
assets, checks their SHA-256 and uses them. `BEND_KUBE_LIBSSL` and
`BEND_KUBE_LIBCRYPTO` name other files. If OpenSSL cannot load,
`vk8s create` warns once and runs without the image cache and the layer
store (nodes pull images themselves, slower), and the commands that need
the Kubernetes API stop with a message naming the fix. Linux hosts need
the `libssl3` package, which most distributions install.

## Install (Linux arm64)

```sh
curl -fLo vk8s https://github.com/chenhunghan/bend-vk8s/releases/download/v1.36.6-0c159773/vk8s-linux-arm64
chmod +x vk8s && sudo mv vk8s /usr/local/bin/
vk8s create demo                    # native on Linux by default
vk8s create demo --backend vm       # or a KVM VM per node, or --backend container (as root)
```

On Linux, `vk8s create` uses native mode unless `--backend` says
otherwise; on macOS the default is a VM per node. Native mode needs `unsquashfs` (squashfs-tools), `cpio`, `iptables` and
`kubectl`, and runs sudo for the root steps, printing each.
For ARM64 v1.36.6 builds using the Hadron guest, native mode also needs
`/lib/ld-musl-aarch64.so.1` (`sudo apt install musl` on Debian or Ubuntu).
VM and container modes include their own musl loader. The KVM VM
backend on arm64 is built but unverified (no arm64 KVM host was available).
Linux x86_64: `vk8s-linux-amd64` from release v1.36.6-fe20fbe1.

The macOS binary is ad-hoc signed with the Hypervisor entitlement (no Developer
ID). Download it with curl as above: a browser marks the file quarantined,
and Gatekeeper then refuses it until you run
`xattr -d com.apple.quarantine vk8s`. On first use it downloads the guest
assets of the same release and checks each archive's SHA-256 against the
hashes built into the binary.

## Quick start

```sh
vk8s create demo               # downloads the pinned guest assets once, boots, connects
kubectl get nodes              # vk8s_demo is now the current context
vk8s create big --nodes 2 --backing-store etcd   # 1 control plane + 2 worker VMs
vk8s create sandbox --gvisor   # adds the gvisor RuntimeClass (runtimeClassName: gvisor)
vk8s list                      # NAME STATUS CONNECTED AGE (--output json)
vk8s connect demo -- kubectl get ns
vk8s delete demo               # graceful power-off; removes the vk8s_demo context
```

A cluster with one worker is ready in about 22 s; a single node in a few
seconds. A 3-VM etcd cluster passes the CNCF certified-conformance suite:
450 passed, 0 failed. So does a classic-mode cluster (vcluster's
conformance profile) over a vk8s host cluster.

## Commands

| Command | What it does |
|---|---|
| `create NAME [--nodes N] [--backing-store sqlite\|etcd] [--gvisor] [--cpus N] [--memory MiB] [--port P]` | boot a cluster; connects unless `--connect=false` |
| `create NAME --upgrade [...]` | recreate on the current assets with new settings, keeping the data (a change of only the host sockets or the setup script applies without a restart) |
| `create NAME --host-kubeconfig F [--host-namespace NS] [-f vcluster.yaml]` | classic mode: the control plane in a VM, workloads synced to a host cluster |
| `connect NAME [--print] [--update-current=false] [-- CMD]` | add the context, print the kubeconfig, or run a command |
| `list`, `describe NAME [--config-only] [-o json]`, `logs NAME [COMPONENT]` | inspect |
| `pause NAME`, `resume NAME` | put every VM of a cluster to sleep (hibernate; see [Sleep when idle](#sleep-when-idle)) or wake it |
| `snapshot create NAME PATH [--format vm\|open]`, `restore NAME PATH` | vm (default): a tar.gz of the control plane's disk with vk8s's metadata.json first (the layout is vk8s's own; vind's archive also starts with a metadata.json but holds Docker volumes, so the two do not interchange). open: vcluster's snapshot archive of the store, standalone clusters only, no pause (docs/SNAPSHOT.md). restore reads either |
| `node add NAME [--count N]`, `node delete NAME NODE [--drain=false]` | add or remove worker VMs |
| `cache start\|stop\|status` | the shared pull-through image cache that every cluster uses |
| `cache prune [docker.io\|registry.k8s.io\|ghcr.io\|quay.io]` | empty the whole cache, every blob of all registries (a REGISTRY: only that one); see [Image cache](#image-cache) |
| `assets prune [--dry-run]` | remove superseded guest asset versions from ~/.vk8s/assets |
| `delete NAME [--delete-context=false]` | graceful stop and cleanup |

## Optional features

gVisor and the etcd backing store are off by default, and their binaries
are optional asset sets that vk8s fetches (SHA-256 checked) and attaches
only when a cluster asks for them: `vk8s create NAME --gvisor` adds the
`gvisor` set to every node and a `gvisor` RuntimeClass (pods that set
`runtimeClassName: gvisor` run under runsc; runc stays the default), and
`--backing-store etcd` adds the `etcd` set to the control plane. `create`
names the features that are off and their flags in one line. The choice
is kept in the cluster's cluster.env (`GVISOR=1`, `STORE=etcd`), so
`create --upgrade`, `node add`, `restore` and `certs rotate-ca` attach the
same sets (`create --upgrade --gvisor=false` turns gVisor off). On the
container backend the node host VM of a Mac is shared by every container
cluster, so gVisor there is the node host's: it has the gvisor set once a
cluster asked for it. NetworkPolicy (kube-router) is always on.

## Host-integrated workloads

Three `vk8s create` options give every VM node of a cluster a part of
the host, for a workload that works on the host's files and talks to a
program on the host (VM backend only; the container and native backends
and classic mode refuse them):

```sh
vk8s create dev \
  --mount "$HOME" --mount "$HOME/work:rw" \
  --host-socket "/run/user/$(id -u)/app.sock=$HOME/Library/Application Support/app/app.sock" \
  --node-setup "$HOME/work/node-setup.sh"
```

- `--mount HOSTDIR[:rw]` (up to 6): the directory appears in each node
  at the same absolute path, read-only unless `:rw`, mounted before
  containerd and the kubelet start, so pods use it as a `hostPath`
  volume. Mounts nest: a writable sub-folder of a read-only mount works,
  in any order of the flags. The path must be an existing directory with
  no comma or newline, outside the node's own directories (`/etc`,
  `/usr`, `/var/lib`, `/run`, ...). Every file belongs to the host user:
  the node sees the host's uid, gid and mode, so a pod running as that
  uid (`runAsUser`) or as root writes a `:rw` mount, and any other uid
  gets what the mode gives others. Files a pod creates belong to the
  host user on both sides, whoever made them; `chmod` reaches the host,
  `chown` changes nothing. A Linux binary runs from a mount. A read-only
  mount refuses every write on the host side too.
- `--host-socket GUESTPATH=HOSTPATH` (up to 8): each node listens on the
  Unix socket GUESTPATH (mode 0666, its directories made), and every
  connection reaches the host's Unix socket HOSTPATH, which may hold
  spaces, be longer than a socket path and appear after the cluster
  started. A pod mounts GUESTPATH as a `hostPath` of type `Socket`. A
  side that shuts down its writes still gets the other's answer.
- `--node-setup SCRIPT`: a path in the node, normally under a mount.
  PID 1 runs it with `/bin/sh` as root at every boot, after the mounts
  and the sockets and before containerd. Its output is in the node's
  logs (`~/.vk8s/clusters/NAME/share/logs/node-setup.log`); when it
  does not exit 0, `create` prints a warning and the node starts
  anyway. The library folders (`/lib`, `/usr/lib`) are read-only. The
  guest has glibc and `libgcc_s.so.1`, what a Rust or C++ program
  loads; a program that needs another library brings it and sets
  `LD_LIBRARY_PATH`, or links it statically. The rest of the node's
  root is a tmpfs: the script can write
  `/usr/local/bin`, `/etc` and `/var/lib` (but `/var/lib/vcluster` is
  the data disk, which outlives a boot), and all of it is gone at the
  next boot, when the script runs again. With a script, containerd
  imports `/etc/containerd/conf.d/*.toml` and has `/usr/local/bin`
  first on its PATH, so the script adds a runtime handler with a
  drop-in and a `containerd-shim-NAME-v2` binary:

  ```toml
  version = 3
  [plugins."io.containerd.cri.v1.runtime".containerd.runtimes.NAME]
    runtime_type = "io.containerd.NAME.v2"
  ```

The three are recorded in the cluster's cluster.env (`MOUNT_<i>`,
`HOST_SOCKET_<i>`, `NODE_SETUP`), so `create --upgrade`, `node add`,
`certs rotate-ca` and a restored snapshot keep them. On `create
--upgrade` a kind of flag that is given replaces that kind's record, and
the value `none` empties it (`--mount none`). The script does not run
again for `vk8s pause` and `resume`.

`create --upgrade` changes a running cluster without restarting its
VMs when only its host sockets change or `--node-setup` is given again,
so its pods keep running. The same command (same `--cpus`, `--memory`,
`--mount`s, idle limit and so on) with a socket more or less, or with
`--node-setup` to run the script again after the program it installs
was rebuilt, prints `Applied the change to virtual cluster NAME without
a restart` and what changed. Each node then serves the new socket list
(connections open through a socket that stays are cut once) and runs
the script as boot does. Anything else restarts the VMs as before:
other CPUs, memory, store, workers, mounts, gVisor, idle limit or port,
other guest assets (another vk8s release, or any `VK8S_ASSETS` build),
the first host socket of a cluster (its VMs have no vsock device yet),
a first or a removed setup script, a VM that is not running, or a plain
`--upgrade` with nothing to apply. A script that does not exit 0 on the
live run, or a node that does not answer, also restarts the VMs, and
`create` says so. A cluster made before this change restarts once on
its next upgrade, which records its guest assets (`ASSETS` in
cluster.env).

## Reduce CPU use while awake

For a lightly used two-vCPU development VM, try this on a fresh boot
with a host and guest built from this checkout.

```sh
VK8S_GOMAXPROCS=1 VK8S_PIN_SERVICES=1 vk8s create demo --cpus 2 --connect=false
```

`VK8S_GOMAXPROCS=1` limits Go parallelism per process.
`VK8S_PIN_SERVICES=1` separately asks Linux to run kube-apiserver,
kube-controller-manager, kube-scheduler, kubelet and kine on guest CPU 0.
The container runtime and pods keep access to both vCPUs. These services
compete for one CPU under load, so leave pinning off for busy clusters.
Both settings default to off. Set them again on later cold boots.
Waking a sleeping VM retains its existing settings.

New standalone SQLite VMs created without workers or a values file
skip the API server watch cache to reduce idle CPU. Watches still
work, but listing hundreds of objects can take about twice as long.
For a list-heavy cluster, set
`controlPlane.distro.k8s.apiServer.extraArgs` to
`["--watch-cache=true"]` in your values file. Any nonempty values file
takes precedence over the generated settings. Adding workers later
leaves the original control plane unchanged.

On the pinned Kubernetes v1.36.6 guest, these new single-node VMs
also skip the API server identity Lease and the proxy for requests
between API servers. The node still renews its own Lease. If a tool
discovers API servers through Leases in `kube-system`, supply a values
file with `["--watch-cache=false"]` as the API server's `extraArgs`
to keep upstream identity settings. Older clusters retain their
settings. On a cold boot with a different Kubernetes version, vk8s
removes the version-specific flags from its own generated file.

To try the earlier one-vCPU profile with an explicit values file, from the
repository root, run

```sh
VK8S_GOMAXPROCS=1 vk8s create small --cpus 1 --memory 1536 --connect=false -f docs/examples/low-idle-cpu.yaml
```

All pods share the single CPU with the control plane.
In [one ten-minute awake trial](docs/ref/footprint-2026-12-11.md#one-vcpu-with-the-watch-cache-off-2026-12-13)
this used 5.148% of one core and 937 MiB of host physical memory. The
trial used a size-optimized build with 64 KiB XZ role disks.

## Sleep when idle

A cluster sleeps after 15 minutes with no Kubernetes API use
(`vk8s create --idle-sleep D`, or `VK8S_IDLE_SLEEP`; minutes, or a
duration such as `90s` or `1h30m`; `0` never sleeps). "No API use"
means no connection through the cluster's API port: kubectl, a client,
a `kubectl logs -f` or a watch all keep it awake. Workloads inside the
cluster do not: a sleeping cluster's background work pauses (a Job, a
build, a CronJob that comes due) and continues when the cluster wakes.
For long unattended jobs, create the cluster with `--idle-sleep 0` or a
longer limit.

Asleep, each VM hibernates: it stops, its RAM goes into a file in its
folder, and the VM process keeps a few MiB (a cluster with one worker
went from 1637 MB to 14 MB on an M2 Pro). The next connection to the API
port wakes it; the API answers in under a second, and memory comes back
page by page as the guest uses it. Pods keep their memory and their
connections inside the cluster; a connection to an outside server may
have been dropped by that server. Only the API port wakes a cluster:
traffic to a NodePort or a LAN address does not. `vk8s list` shows a
sleeping cluster as `hibernated`. If the VM process ends while it sleeps
(a reboot), the cluster boots again from its disk, as after a power cut.

## Image cache

`vk8s create` starts the image cache on the host (`vk8s cache serve`, a
process of vk8s itself; its blobs in `~/.vk8s/cache/store`): pull-through
registries for docker.io, registry.k8s.io, ghcr.io and quay.io on
127.0.0.1:15001-15004. Every cluster's containerd pulls through it and
falls back to the upstream when it does not answer. `VK8S_CACHE=off`
skips it. It uses a few MiB of memory (the VM it replaced took 1 GiB).
`VK8S_CACHE_PORT` moves it to other ports (see "A second instance on one
host").

- There is no size cap. You decide when to free space.
- A cached blob expires 72 hours (3 days) after its last use; every pull
  served from the cache is a use. The mirror sweeps expired
  blobs hourly and schedules an earlier sweep 11 minutes after a fill.
  A burst of fills keeps the earliest scheduled sweep.
- An image is not kept twice. Once the shared layer store holds a layer,
  the cache drops that layer's compressed blob at the first sweep 10
  minutes later, unless a node asked the cache for it meanwhile (nodes on
  the layer store never do; a node without it, `VK8S_LAYERS=0` or another
  backend, gets the blob from the cache or, after the sweep, through the
  cache from the registry). Manifests and configs stay for the 72 hours.
- `vk8s cache status` shows the state, the size of each registry and the
  total, the store's path and the expiry. A `data.img` left by the image
  cache VM of an older vk8s is named with its size.
- `vk8s cache prune` empties the whole cache, every cached blob of all
  four registries, whatever its age; `vk8s cache prune REGISTRY` empties
  one registry. Pruning all of them also removes an older vk8s's
  `data.img`. Running clusters keep working: they pull from the upstream.
- `vk8s cache start` stops the image cache VM of an older vk8s, if one
  runs, and starts the host cache in its place.
## Shared layer store

VM nodes and node containers share image layers by default;
`VK8S_LAYERS=0 vk8s create NAME` turns the shared layer store off. The host keeps each image layer once,
as one read-only squashfs image `~/.vk8s/layers/<hex>.sqfs`
(`src/layers/sqfs.bend`, `docs/ref/layers-sqfs.md`). New layers use zstd
when the host has libzstd (on macOS, `brew install zstd`), otherwise
the built-in LZ4 compressor. Existing layers stay readable and keep
their original format. Each VM node sees
the store read-only at `/mnt/layers-store` and loop-mounts the images
its pods use under `/mnt/layers`. On a Linux host a node container binds
the store read-only (and the host's `/dev`, for the loop devices). On
macOS the node containers run in the node host VM: the Mac shares the
store into that VM once, read-only, when the VM starts, each node
container binds it from there (and the VM's `/dev`), and the nodes ask
the filler on the Mac at `10.0.2.2:32000`, as a VM node does, with no
rule added in the VM (`src/cli/nodehost.bend`, `Nh.layers_*`). A node
host that started with `VK8S_LAYERS=0` has no store until it stops with
its last container cluster; `vk8s create` says so. A
native cluster's host node uses the store only with `VK8S_LAYERS=1` at
create: it reads the store where it is and loop-mounts the images under
its own data dir, `/var/lib/vk8s/NAME/node/layers`, which the unit's
restart and `vk8s delete` unmount (its snapshotter is the guest binary
of the assets' base disk, which needs glibc 2.38 on the host; without it
create says so and leaves the store off). It is opt-in there because
only one native cluster runs a host's node: that one cluster keeps the
copy it unpacked beside the store's, 1.32 to 1.38 times the disk, and
gains nothing until another cluster uses the same store. It needs guest assets with the layer image snapshotter (the
`loop` module and `Snapd.ensure`); older assets ignore the store and
unpack per node.

A node container (on a Linux host or in the macOS node host) and a
native host node do not wait for a layer the
store lacks (`Ask.nowait.v4`, `src/layers/ask.bend`): containerd fetches
and unpacks it on the node, as with the store off, and that node keeps
its copy. The node's snapshotter asks the filler once its pull activity
has stopped for 3 s, so the fill does not slow the pod's start, and the
next node, or the next cluster, mounts the layer from the store. A layer
the store already holds is mounted from it, also over or under a layer
the node unpacked itself. A VM node waits for the fill, as before (the
same fill takes 1.2 s on a Mac and 4.4 s on a 4-core Linux runner, where
containerd's whole pull takes 2.7 s).

Measured on GitHub's Linux runners (CI run 45760130791,
`tests/container_layers.sh` and `tests/native_layers.sh`; a cluster of
two node containers, store off against on, an empty store at the start):

| | arm64 off | arm64 on | amd64 off | amd64 on |
|---|---|---|---|---|
| nginx:1.27 cold, run to Ready (s) | 3.4 | 3.4 | 3.7 | 3.4 |
| six images cold, summed (s) | 12.8 | 13.7 | 12.5 | 13.0 |
| nginx warm, on the other node (s) | 3.2 | 1.2 | 3.1 | 2.0 |
| disk, nodes + store, the first cluster (MiB) | 995 | 934 | 905 | 932 |
| disk, the second node (MiB) | 490 | 222 | 486 | 213 |
| disk, the next cluster's two nodes (MiB) | | 60 | | 63 |
| the next cluster's first nginx pod (s) | | 1.9 | | 1.7 |

The first node to pull an image keeps the copy it unpacked, so a host's
first cluster on an empty store saves nothing (a single native host node
takes 1.32 to 1.38 times the disk, its own copy and the store's, which
is why it is opt-in there); the
second node and every later cluster stand on the store. With
`VK8S_LAYERS=1` a native host
node's first nginx pod is Ready in 2.4 to 3.2 s with the store on and in
2.6 to 4.6 s with it off (six runs), and the next native cluster's in
1.1 to 2.8 s with a data dir of 0.22 to 0.27 of the size.
`docs/STATUS.md` has the other runs and what the numbers leave open.

The node host path, measured on a Linux runner with KVM
(`VK8S_NODE_HOST=vm`, CI runs 45784489744, 45790503240 and
45797556712, `tests/nodehost_layers.sh`; two one-node clusters in one
node host, store off against on): ten cold starts summed 59.7 and 55.7
s (one pull varies by seconds either way on these runners); the second
cluster's first nginx pod 4.9 to 7.3 s and 1.9 to 2.6 s; the node
host's data disk plus the store 1464 to 1553 and 1050 to 1092 MiB after
four pods, and the second cluster's nginx pod adds about 250 MiB to the
data disk with the store off and 2.5 MiB with it on.
After a cluster's delete the node host's PID 1 says on its console what
of the cluster is left (`node host: after NAME: no mount and 0 rules of
it left, N loop devices in use`). On an Apple silicon Mac (2026-11-27): six
cold starts sum to 32.9 s with the store off and 33.4 s with it on, the
same images in the other cluster 33.5 s and 20.9 s, and the data disk
plus the store 1533 and 1111 MiB.

A VM node reads the layer images from a pack disk, not through the
share (`src/layers/pack.bend`, bend-vmm's `--pack`): one read-only
virtio-blk disk per VM that the images join as the node mounts them.
The node's snapshotter asks the filler for a layer the store holds
(`pack <vm> <key> <chain>`), the filler has the VM's control socket add
the image (`pack add PATH`) and answers where it is (`at <offset>
<length>`), and the node mounts that range through a loop device with
the offset and a size limit. When the node's last snapshot on a layer
goes, it unmounts the layer and the filler ends its entry (`drop`,
`pack drop OFFSET`). `<key>` is a random key the host writes into the
VM's share at each start, so only that node's root can ask for its
pack. `vk8s layers gc` keeps every layer that is live on a running or
hibernated VM's pack. The share stays for the store's probes, the
layers' records and as the fall back: no answer, a "no" (a filler from
before the pack answers so), or a failed mount ends in the loop mount
from the share. `VK8S_PACK=0 vk8s create NAME` starts the VMs without a
pack. A VM gets `VK8S_PACK=<vm>` on its kernel command line only when
its host started it with `--pack`, and a node uses the pack only then,
so older guest assets on this host and these assets on an older host
both keep the share. After a restart the pack is empty and the node
asks again for each layer its snapshots stand on; a hibernated VM keeps
its pack. Cold, a pod reads its 200 MB nginx root file system in 0.23
to 0.28 s from the pack and in 1.8 to 2.2 s through the share (an M5
Pro Mac; `scripts/bench/pack-read.sh`).

The store fills itself while nodes pull:

- **Who asks.** The node's snapshotter asks when containerd prepares a
  layer that the store does not have. containerd then sends the image's
  name and digests as labels (`disable_snapshot_annotations = false`,
  `src/guest/plan.bend:2642`). There is no ask for images that
  `ctr images import` loads, or for a registry that the image cache does
  not serve (`Ask.of_labels.v2`, `src/layers/ask.bend:119-130`).
- **The wait.** A VM node waits at most 60 s for the answer
  (`Ask.wait.max.v2`, `src/layers/ask.bend`). Other snapshotter calls go
  on while it waits (`host/snapshotter.bend`). A node container and a
  native host node wait only for a layer the store holds (the answer
  comes at once); for any other they keep the ask until the pull is over
  (`Ask.waits.v4`, `Ask.later.due.v4`).
- **The fallback.** When the layer is still not in the store, the node
  unpacks it on its own disk, as it does without the store. This happens
  after a "no", after 60 s with no answer, or when the filler does not
  run. A pull never fails because of the ask
  (`host/snapshotter.bend:42-47`).
- **The filler.** `vk8s layers serve` answers the asks. It listens on
  `127.0.0.1:32000` (`src/layers/ask.bend:330-331`); a node reaches it as
  `10.0.2.2:32000` (`VK8S_LAYERS_PORT` moves it). It fetches the image by its manifest digest from the
  image cache, checks every digest, and publishes the layers. So it
  fills only public images that the image cache can read. A private
  image gets a "no", and the node unpacks it. It talks to the image
  cache in plain HTTP on 127.0.0.1, so the nodes and the filler share
  one registry fetch for each blob. It takes a blob that the cache
  already stores as a hard link, with no copy. When the cache does not
  run, or does not answer a request with a 200, the filler asks the
  registry itself (`host/layers/fill.bend`, `Lf.fill.port.v4`).
- **Start and log.** `vk8s create` starts the filler unless
  `VK8S_LAYERS=0` is set or something listens on the port already
  (`host/vk8s.bend:722-726`, `src/layers/serve.bend:271-272`). Its log
  is `~/.vk8s/layers-serve.log` (`src/layers/serve.bend:275-276`). One
  filler serves every cluster, and nothing stops it, as nothing stops
  the image cache (`host/vk8s.bend:717-721`). When it does not start,
  `vk8s create` prints a warning and the nodes unpack their layers
  themselves (`host/vk8s.bend:714-715`).
- **Caps.** At most 4 image fills, 64 waiting asks and 128 connections
  at once (`src/layers/serve.bend:45-54`). Past a cap the answer is "no"
  ("the filler is busy") and the node unpacks the layer itself. Asks for
  one image share one fill.
- **Blobs.** An automatic fill removes each compressed blob from
  `~/.vk8s/oci` after it publishes the layer, because the image cache
  keeps a compressed copy (`Fill.blob.drop.v2`,
  `src/layers/fill.bend:983-989`; `host/layers/serve.bend:172`). It
  also lapses the cache's copy, which then goes at the cache's first
  sweep 10 minutes later unless a node asked for it (`Store.lapse`,
  `src/oci/store.bend`; `Lf.blob.lapse`, `host/layers/fill.bend`;
  `docs/ref/layers-compress.md`).

Two hidden commands work on the store by hand:

- `vk8s layers fill IMAGE` fills the store with one image from the image
  cache. It keeps the compressed blobs in `~/.vk8s/oci` for 72 h
  (`host/layers/fill.bend:1101-1104`).
- `vk8s layers gc` removes layers that no node holds and that no fill
  used for 72 h (`src/layers/store.bend:44-45`). It keeps every layer a
  node of any cluster holds, including a stopped one. You rarely need
  it: `vk8s layers serve` runs the same gc a minute after it starts and
  then once an hour. One gc runs at a time (`~/.vk8s/layer-locks/gc`),
  and a round that removes nothing writes nothing to its log.

Each layer has its own lock in `~/.vk8s/layer-locks`. A fill and a gc
can run at the same time, and two fills of one layer publish it once
(`host/layers/fill.bend:57-65`).

## A second instance on one host

The image cache (127.0.0.1:15001-15004), the layer filler (32000) and
the node host's API forwards (16401-16416) are one set per home. A second
vk8s home (another `HOME`) beside an installed vk8s takes its own ports:

- `VK8S_CACHE_PORT`: the first of the cache's four ports (default 15001).
- `VK8S_LAYERS_PORT`: the filler's port (default 32000).
- `VK8S_NODEHOST_PORT`: the node host's base; cluster k is on base + k,
  k in 1..16 (default 16400).

A value other than the default must lie in 32001..32767 with its whole
block, and the blocks must not overlap; vk8s refuses other values. With
no setting nothing changes. The first command with other ports writes
them to `~/.vk8s/ports`; later commands read that file and refuse a
setting that names other ports. `~/.vk8s/reserved-ports` (one port per
line, optional) lists API ports vk8s does not hand out.
`scripts/isolated.sh [--home DIR] CMD...` runs CMD as such an instance
(`~/vk8s-rc`, ports 32100/32110/32200, the candidate `out/vk8s`), and
`tests/isolation.sh` checks that it leaves the other instance alone
(docs/ref/isolated-instances.md). Linux native clusters stay one set per
host.

## Classic mode

```sh
vk8s create vc --host-kubeconfig ~/.kube/host.yaml        # namespace vcluster-vc on the host
vk8s create vc --host-kubeconfig host.yaml -f docs/examples/conformance-classic.yaml
vk8s delete vc                                            # also removes what it made on the host
```

The virtual control plane runs in a VM. vcluster's syncer, rewritten in
Bend, places pods, services, configmaps, secrets and the rest on the host
cluster. Its fake kubelet serves `kubectl logs`/`exec`. The API server
reaches webhooks, aggregated APIs and pods through a konnectivity agent on
the host (docs/DESIGN.md).

## Building from source

Host and guest builds compile Bend's generated CPU code serially
with `-Oz` by default. The macOS host uses five parts, the Linux host
uses 32 and the Linux guest uses 20. These builds require Python 3
and the Bend 2.0.40 C layout. Host builds also use `patch` to apply
vCPU wait, disk I/O, balloon memory and sparse snapshot fixes to the pinned VMM.
Check these integrations without starting a VM by running
`python3 tests/vcpu_wait.py`, `python3 tests/disk_iov.py`,
`python3 tests/ram_release.py`, `python3 tests/ram_settle.py` and
`python3 tests/ram_write.py`.
Run `python3 tests/io_wait.py`, `python3 tests/compact_mac.py`
and `python3 tests/compact_guest.py`
when changing compilers. The Linux tests need Zig. For a single-unit
build with normal unwind tables, set `VK8S_SMALL_BUILD=0`.

Host builds omit local symbols by default. Set `VK8S_KEEP_SYMBOLS=1`
when running `scripts/build-mac.sh` or `scripts/build-linux.sh` to
keep the compiler's symbols for debugging.

Guest assembly uses `llvm-strip` from LLVM to remove debug symbols from
the CNI plugins, kube-router, konnectivity-server and gVisor after
archive verification.
Set `LLVM_STRIP` if the tool is outside PATH and the Homebrew LLVM prefix.

```sh
scripts/guest/fetch-assets.sh  # pinned public binaries -> out/assets/v1.36.6/bin
scripts/guest/images.sh        # preloaded add-on images (optional)
scripts/guest/build.sh         # kernel, initramfs, assets disk -> ~/.vk8s/assets/v1.36.6
scripts/build-mac.sh           # out/vk8s, signed for Hypervisor.framework
VK8S_ASSETS=~/.vk8s/assets/v1.36.6 out/vk8s create demo
```

For ARM64 v1.36.6, the Bend guest builder combines four control-plane
commands as [one executable](docs/ref/kube-multicall.md). With Zig 0.14.1
or 0.17.1 it also combines kubelet and kubeadm on the node disk
and builds Kine with only the SQLite driver. Guest builders
need Go 1.21 or later with toolchain downloads enabled, or Go 1.26.10
on PATH. Allow 8 GiB of temporary space for the first build. Users
installing released clusters download prebuilt disks as usual.

On ARM64 and AMD64, `scripts/guest/build.sh` uses XZ when both the
kernel configuration and sqfstar support the target branch filter
(`arm64` or `x86`). The common disk uses 256 KiB blocks and the role disks use
1 MiB blocks. Other builds default to Zstd. The build verifies XZ disks
with unsquashfs. XZ reduces disk usage but can increase cold read time,
CPU and memory use. See the [role comparison](docs/ref/footprint-2026-12-11.md#xz-role-images)
and [base comparison](docs/ref/footprint-2026-12-11.md#common-guest-disk-2026-12-13).

Builders can override `VK8S_BASE_COMPRESSION` and `VK8S_ROLE_COMPRESSION`
independently with `zstd`, `xz-64k`, `xz` or `xz-1m`. Installed clients
continue to download the disks pinned in their release manifest.

`scripts/release-assets.sh` packs one arch's assets for a release and pins
their SHA-256 in src/cli/manifest_<arch>.bend; a released binary needs
nothing else but OpenSSL 3 on the host (see Install). The arm64 release carries `vk8s-darwin-arm64` and
`vk8s-linux-arm64` (the same arm64 assets), the amd64 release
`vk8s-linux-amd64`. See docs/RELEASE.md.

## A Linux dev VM on the Mac

`scripts/dev/linux-vm.sh` boots a Debian trixie arm64 VM with systemd
under vk8s's bend-vmm, shares this repository at `/repo` and prints an
ssh command (`127.0.0.1:2222`, user `dev`, passwordless sudo). Use it to
run `vk8s-linux-arm64` in container, native or gVisor mode on a Mac. CI
builds and boot-tests the image (job `dev-vm`). See docs/ref/dev-vm.md.

## Verification

`bend PROOF.bend` (ALL PROOFS CHECK, also with `--verdict`) and
`scripts/check.sh` (proofs, the ratchet of laws/done, tests, and host
compile) gate every change. Laws transcribe vcluster's own Go tests;
`scripts/conformance.sh` runs sonobuoy, and `scripts/soak.sh` runs the soak.

## License

vk8s is licensed under the [Apache License 2.0](LICENSE).
[NOTICE](NOTICE) says what it is derived from: vCluster by Loft Labs
(Apache-2.0), whose behaviour and tests it follows without holding any of
its source files.

A release also holds third-party programs under their own licenses: the
Linux kernel and BusyBox (GPL-2.0), Kubernetes, etcd, containerd, runc,
gVisor, kube-router and others (Apache-2.0), and parts of Debian.
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) lists each with its
version, its license and where its source is. From the release after
v1.36.6-229e3489 on, every release carries the three files.
