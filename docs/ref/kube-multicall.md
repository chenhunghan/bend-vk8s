# Sharing a Kubernetes executable across control-plane processes

This is an offline build experiment for Kubernetes v1.36.6. Production
vk8s still downloads the published role disks. The [live measurements](production-footprint.md)
use those downloads.

## Result on ARM64

The four Linux executables for kube-apiserver, kube-controller-manager,
kube-scheduler and kubectl total 240.94 MiB in the release inputs.
The combined executable is 113.31 MiB. The role also contains the
unchanged Kine and etcdctl. We rebuilt both sides with the same
`scripts/guest/mksqfs.sh` settings per row and read the files back.
The release executables and the probe use the same Kubernetes commit,
Go version, build tags and CGO setting. The linker metadata differs.

| Control-plane disk, KiB | Separate files | One file and three links | Saved |
| --- | ---: | ---: | ---: |
| Zstd, 256 KiB blocks | 74,084 | 42,956 | 42.0% |
| XZ, 1 MiB blocks, ARM64 filter | 54,032 | 31,640 | 41.4% |

The Zstd control matches the allocated size of the published role.
These savings apply only to that disk. Neither image has booted in
a guest. No memory, idle CPU or upgrade improvement is established.

## Why keep separate processes

Kubernetes exposes [command constructors](https://github.com/kubernetes/kubernetes/blob/v1.36.6/cmd/kube-apiserver/apiserver.go)
but [does not support importing its internal packages as libraries](https://github.com/kubernetes/kubernetes/blob/v1.36.6/README.md).
[K3s embeds the commands](https://github.com/k3s-io/k3s/blob/main/pkg/executor/embed/embed.go)
using [its own Kubernetes fork](https://github.com/k3s-io/k3s/blob/main/go.mod).
For vk8s the smaller maintenance commitment is to build inside the
upstream tree. The probe adapts only the package and function names
of four entry points in a temporary directory. No Kubernetes Go source
is vendored into vk8s.

The guest supervisor already supplies the invoked path in argv[0].
Three relative symlinks point at the same executable. Dispatch by
basename preserves each command's startup, flags, signals and exit path.
Each process still has its own Go heap, API clients and informer caches.
Linux can share clean executable pages for the same inode. All linked
packages still initialize in each process, so extra initialization may
offset those gains. Measure per-process PSS, host physical footprint,
idle CPU and startup latency before considering a rollout.

Keep kubeadm on the node disk so worker-only hosts can still join
without downloading the control plane. Keep kubelet separate because
its release build enables CGO. Kube-proxy stays in its existing image.

## Reproduce the build

Use Python 3.11+, Go 1.26.10, the normal guest packaging tools and the
v1.36.6 ARM64 inputs from `scripts/guest/fetch-assets.sh`. Start in
the repository root. Allow space for Go's build cache. The probe
checks the archive hash before extraction and uses upstream's vendored
dependencies offline. It refuses to overwrite an existing output.

```sh
set -eu
d=$(mktemp -d)
rev=1b2171b110bb2a2542e1322035c6583ec86eb976
curl -fsSL "https://codeload.github.com/kubernetes/kubernetes/tar.gz/$rev" -o "$d/src.tgz"
python3 scripts/bench/kube-multicall.py "$d/src.tgz" "$d/native" --native
python3 scripts/bench/kube-multicall.py "$d/src.tgz" "$d/combined"
old=out/assets/v1.36.6/bin
cp "$old/kine" "$old/etcdctl" "$d/combined/"
export ARCH=arm64 SQFSTAR_PROCESSORS=1
for codec in zstd xz-1m; do
  for variant in original combined; do
    bin=$old
    if [ "$variant" = combined ]; then bin=$d/combined; fi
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

## Version and upgrade design before production use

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
