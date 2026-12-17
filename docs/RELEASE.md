# Releasing vk8s

The maintainer publishes releases. Scripts here prepare files and print
hashes; none of them uploads anything.

## One release per asset arch

A release is a GitHub release whose tag is the asset version that
`scripts/release-assets.sh` computes (`v1.36.6-<8 hex>`, a hash of the
archives). Each arch has its own assets, so its own version and its own
release (docs/ref/explore-linux-hosts.md D2 a). Each binary pins its
arch's version and SHA-256 hashes in `src/cli/manifest_<arch>.bend` and
downloads its assets from the release of that version.

On a fresh download of v1.36.6-0c159773 (arm64) or v1.36.6-fe20fbe1
(amd64), the installer backports the read-only disk read-ahead limit
from `scripts/guest/stage0.sh` into `vk8s.cpio`. It verifies the archive
against the manifest first. It replaces the staged image only if the
entire result matches the second SHA-256 in `Assets.boot.select`.
Otherwise it keeps the original. Existing installs and local guest
directories stay unchanged.

When updating the pins to guests built with the current stage0 script,
retire the corresponding backport. The offsets and output digests apply
only to those two archives.

| Release | Binaries | Guest assets |
|---|---|---|
| arm64 (`manifest_arm64.bend`) | `vk8s-darwin-arm64`, `vk8s-linux-arm64` | arm64 base files and role sets |
| amd64 (`manifest_amd64.bend`) | `vk8s-linux-amd64` | amd64 base files and role sets |

`vk8s-linux-arm64` uses the same arm64 assets and role sets as
`vk8s-darwin-arm64`, so both go on the arm64 release.

## Pinned build inputs and their mirror

The guest build downloads third-party files, each pinned by a hash
(`scripts/guest/pins.sh`, `debs.lock`, `fetch-assets.sh`, `kernel.sh`).
An origin does not keep a pinned file for ever. Alpine keeps only the
newest build of a package in a branch, so the pinned `linux-virt` and
`busybox-static` packages leave Alpine's mirrors some days after they are
pinned (this broke every build in November 2026, when 6.18.65 replaced
6.18.64). deb.debian.org drops a package at a point release. The
Kubernetes bundle, gVisor and kube-router each come from one third-party
GitHub release, which its owner can remove. So the release
[`guest-inputs`](https://github.com/chenhunghan/bend-vk8s/releases/tag/guest-inputs)
holds a copy of each. It is a pre-release, never "latest", and not a vk8s
release: it only holds build inputs, and its text lists the license and
the source of each. Each download tries its origin first and takes the
copy when the origin does not answer. The pinned SHA-256 holds for
either, and a source that answers with other bytes fails the build: the
other source is not tried then.

| Files | Name in the release | Pinned in | Origin (override) |
|---|---|---|---|
| Alpine `linux-virt`, `busybox-static` (aarch64, x86_64) | `<arch>-<file>.apk` | `pins.sh` | Alpine's CDN (`ALPINE`) |
| CA bundle | `cacert-<date>.pem` | `pins.sh` | curl.se (`CACERT_URL`) |
| Hadron root supplements (aarch64) | `aarch64-<package>.apk` | `hadron-userspace.py` | Alpine main and community |
| Debian packages (arm64, amd64) | `deb-<pool file>`, `~` and `+` as `_` | `debs.lock` | deb.debian.org (`DEBIAN_MIRROR`); after the copy, snapshot.debian.org |
| Kubernetes bundle, gVisor, kube-router (arm64, amd64) | `kubernetes-<ver>-<arch>-full.tar.gz`, `gvisor-<ver>-<arch>.tar.bz2`, `kube-router_<ver>_linux_<arch>.tar.gz` | `fetch-assets.sh` | github.com (`ASSETS_UPSTREAM`) |

`VK8S_INPUTS_MIRROR` names another copy than the release.

The ARM64 v1.36.6 guest build also uses a source archive from
GitHub codeload by commit and the Go 1.26.10 toolchain. These inputs
are outside the mirror. `host/multicall.bend` checks the
source and Linux executable SHA-256. A first build needs Go 1.26.10
or a Go 1.21+ launcher that can fetch it. Use Zig 0.14.1 or 0.17.1
to [combine the seven Kubernetes commands, kube-router and CoreDNS](ref/kube-multicall.md#one-executable-for-seven-kubernetes-commands)
and build SQLite-only Kine. Verify each `Multi.shared_hash` with
the corresponding toolchain and extract node.img and control-plane.img
into the same directory to test the six Kubernetes paths and kube-router. Run
`tests/proxy_multicall.sh KUBERNETES_SOURCE.tgz` for the seventh entry
and kubeadm fallback. On a fresh disposable ARM64 VM, run
`tests/local_network_e2e.sh /path/to/vk8s NAME` before the NetworkPolicy
checks to verify proxy replacement when the first worker joins.

The first Kine build fetches the pinned loft-sh/kine tarball and Go modules
listed in its go.mod and go.sum. Check the source, original executable
and per-toolchain hashes in `src/guest/kine.bend` when changing the
bundle. Record the exact Zig version for reproducibility.

When changing Kubernetes versions, review the [node build overlay](ref/kube-multicall.md#node-cli-dependencies-on-arm64)
against kubeadm's uses of generic CLI flags. Run
`tests/node_multicall.sh KUBERNETES_SOURCE.tgz` with the pinned Go
toolchain and verify worker join on the booted candidate.

The shared build also resolves CoreDNS 1.14.2 through the Go module
cache. On upgrades, verify the [CoreDNS source checks](ref/kube-multicall.md#generating-the-shared-coredns-entry-points-in-bend),
the dependency digest in `scripts/guest/dns-overlay.py` and both Zig
output hashes. Confirm the node image contains `vk8s-dns-v1` only
with the verified shared executable. Run `tests/local_dns.py` with
Python 3 and check Service resolution and custom Corefiles in the
guest before and after the first worker joins. Keep the separate DNS
layer for the fallback Deployment.

The combined ARM64 build fetches the pinned kube-router v2.12.0
codeload archive and the go-iptables and go-version module ZIPs from
proxy.golang.org. It verifies all three hashes before extraction.
Check the module contents against kube-router's go.sum when upgrading.
The independent firewall build still uses Go 1.27.5.
Review the hashes and line numbers in `src/guest/firewall.bend` together
when upgrading. Run `python3 tests/firewall.py BUILDER ARCHIVE ORIGINAL BUILT`
with the compiled `host/multicall.bend`, source tarball, stripped input
and standalone executable. Run `tests/netpol_e2e.sh` against a fresh guest
using the combined binary.
See the [controller scope](ref/kube-multicall.md#networkpolicy-controller-on-arm64).

The same ARM64 builds also fetch the pinned CNI plugins source from
GitHub codeload for the matching stripped v1.9.1 binaries. On updates,
review the source revision, file list, original hashes and combined
executable hash in `src/guest/cni.bend`. Verify all four command names,
pod networking, DNS and host port reuse on a fresh node. See the
[CNI build checks](ref/kube-multicall.md#sharing-the-cni-plugins).

For the matching ARM64 containerd v2.2.3 pair the builder fetches the
pinned containerd source archive from GitHub codeload. Check both input
hashes, the source hash and both executable pins in
`src/guest/containerd.bend`. Verify the [two command entry points](ref/kube-multicall.md#sharing-containerd-and-ctr)
in a fresh guest. Only `containerd --version` should include the revision.
Check image import and pod startup with the packaged shim.

When refreshing Kine, review the watch handler, broadcaster, SQL log,
generic queries and SQLite driver against their pinned hashes. The edits in `src/guest/kine.bend`
use line ranges from those exact files. Check the prefix rule, queue
sizes and cancellation path before updating any ranges. Run
`tests/kine_watch.sh /path/to/kine.tgz -race` with Go 1.26.10. This
tests the generated watch handler and SQL dispatch using simulated
time and reopens a SQLite database with the upstream indexes. Verify
[point reads](ref/kube-multicall.md#sqlite-point-reads-on-arm64) with
the new driver before repinning. The [watch benchmark](ref/kube-multicall.md#filtering-sqlite-watch-batches)
also checks delivery as it runs.

For the [local storage connection](ref/kube-multicall.md#sharing-the-api-server-connection-to-kine),
review the pinned Kubernetes storage factory, the client methods
used by the etcd3 store and the watch progress gates when changing
versions. Verify the SHA-256 and line ranges in `Kine.factory` and
run `tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz -race`.
The same command checks [route matching](ref/kube-multicall.md#api-server-route-memory).
Review the vendored go-restful path expression hash, the line ranges
in `Multi.routes` and all matcher call sites on version changes.
Check that watches recover after Kine restarts in a test guest.

The same storage tests exercise the [built-in OpenAPI v2 handler](ref/kube-multicall.md#built-in-openapi-v2-on-arm64).
For a Kubernetes update, review the vendored handler and route hashes,
the line ranges in `Multi.v2_handler` and `Multi.v2_routes`, and each
caller of `InstallV2`. Confirm that only the immutable core delegate
registers `/api/v1` and that no caller relies on its returned Swagger
tree. Check that the CRD and aggregation controllers still update
their schemas after discovery.

The verified ARM64 control-plane image includes `vk8s-paired-v1`.
Check that both listeners start under one PID in the controller manager
log and that scheduler overrides start a separate scheduler. Repeat a
deployment rollout after resume and certificate rotation. See the
[shared controller checks](ref/kube-multicall.md#shared-controller-process-on-arm64).

For a version bump, follow the [role build checks](ref/kube-multicall.md). Other
version and architecture pairs keep the original bundle commands.

Not in the release, each with one source: the kernel.org tarball and
patch and the aports kernel config of `kernel.sh` (kernel.org keeps old
versions; the config is named by its commit), the add-on images of
`pins.sh` and the Debian image `kernel.sh` builds in (by digest, from
their registries).

A pin bump of any of these files:

1. Change the pin where it lives: `alpine_pin` or `CACERT_FILE` in
   `scripts/guest/pins.sh` (and, for `linux-virt`,
   `scripts/guest/kernel.sh`: `KVER`, the patch's SHA-512 and the aports
   commit and its time), as the "Bumping" comment there says;
   `scripts/guest/debs.py --lock` for `debs.lock`; the versions and
   SHA-256 in `scripts/guest/fetch-assets.sh`.
2. Run `scripts/guest/mirror-inputs.sh` (needs `gh` with write access).
   It uploads the newly pinned files and leaves the others, so older
   commits still build. It never replaces a file: a name that is there
   with other bytes is reported and fails the run. It is the one script
   here that uploads. For a new component, add its license and source to
   the release text in that script.
3. CI's `check` job runs `scripts/guest/mirror-inputs.sh --check`: a pin
   whose file is not in the release fails it.

## Gates

- Every push: `scripts/gate.sh` prints GATE PASS. It runs
  `bend PROOF.bend`, `scripts/check.sh` and the kernel's verdict on the
  modules whose laws or proofs differ from origin/main (CI's verdict job
  runs it on every module; a6ccf81 went red there on a law the checker
  accepted, which the push gate did not run then).
- macOS, every release: the push gate and the regression subset
  (scripts/regression.sh, both modes) pass on the release candidate.
- macOS, a release that changes what Kubernetes sees (decided by the
  owner 2026-11-25): certified conformance in both modes
  (scripts/conformance.sh) and the soak (`scripts/soak.sh 10 20`: 10
  create/delete cycles, then a 20-minute workload) pass on the release
  candidate. A release counts when its diff since the last certified
  release touches any of: the guest assets or anything that builds them
  (scripts/guest, host/init.bend, host/snapshotter.bend, src/guest,
  src/layers), control-plane or kubelet flags, networking, the syncer
  (classic mode), the bend-vmm or bend-kube-runtime pins, port
  forwarding, the image cache or the layer filler (host/cache, host/oci,
  host/layers). The diff decides, not the intent of the change.
- macOS, any other release (host-only): no certified run and no soak.
  Its guest assets must be the files a certified release shipped, byte
  for byte (the same asset version; check SHA256SUMS), and its notes
  name that release and its certified runs.
- Once per major change to the guest or to a long-running host process
  (not per release): a 24-hour uptime run of one cluster that idles,
  sleeps, wakes and runs a small workload, with memory, disk and
  restarts recorded in docs/STATUS.md (`scripts/uptime.sh`). The paths
  decide, as for the certified run. A release needs a new run when its
  diff since the commit the last run was built from touches any of:
  what runs in the guest for the cluster's whole life (host/init.bend,
  src/guest, host/gsys.bend, host/host_socket.bend, the guest C effects
  under host/effs, the kernel or its config under scripts/guest), the
  snapshotter as VM nodes use it (host/snapshotter.bend, src/layers),
  the host processes that outlive a command (host/idle_proxy.bend and sleep
  and wake, port forwarding, the layer filler under host/layers and
  host/cache), or the bend-vmm pin. The same list decides whether a
  change that lands while a run is going ends its worth: if it touches
  one of these for VM nodes, the run starts again on the new build; a
  change that only adds a path VM nodes do not take (a container or
  native node's branch, a flag not passed) does not, and STATUS names
  the commit the run was built from and why the later ones do not count.
  The run goes on the release candidate where it can; started earlier,
  it holds only under that rule.
- On a host where someone else runs an installed vk8s, every macOS gate
  above runs as a separate instance through `scripts/isolated.sh` (its
  own home and its own cache, filler and node host ports;
  docs/ref/isolated-instances.md), and `tests/isolation.sh` passes
  there first. Everything the gate starts runs inside it, the load guard
  included: `scripts/isolated.sh scripts/bench/guard.sh watch PID`. A
  guard started beside it, under the real HOME, deleted every cluster of
  the installed vk8s on 2026-12-09; the guard now deletes only clusters
  created during the run, in a home with `.vk8s/ports`
  (tests/guard.sh).
- linux-arm64: the arm64 KVM smoke passes on the emulated KVM host
  (workflow `emulated-kvm`, scripts/smoke-emulated-kvm.sh; GitHub's arm64
  runners have no /dev/kvm, so it runs under QEMU TCG with EL2).
- linux-amd64: CI jobs `kvm-smoke` and `kvm-regression` pass on real KVM.

## Steps, per arch

1. For ARM64 v1.36.6, unpack the `kernel-cloud-arm64` artifact from
   the release commit's successful CI job into a fresh
   `out/build/kernel-cloud-arm64`. The top level must contain `Image`,
   `boot`, `lib` and `SHA256SUMS`. To produce the artifact on Linux
   directly, run `scripts/guest/cloud-kernel.sh`. Its source archive
   and Hadron Cloud configuration pins live in that script. Keep the
   resolved configuration, input sources and tool versions with the
   release records. A fresh build generates its own module signing key.
   Use one artifact for both ARM64 hosts and never publish the private key.
   Pass the same CI run ID to the manual KVM smoke with
   `gh workflow run emulated-kvm.yml --ref main -f kernel_run=RUN_ID`.
   Confirm the workflow reports the Cloud kernel check as passed.

   Build the guest assets with `scripts/guest/fetch-assets.sh`, then
   `scripts/guest/build.sh` (with `ARCH=amd64` for amd64). They go to
   `~/.vk8s/assets/v1.36.6` (arm64) or `~/.vk8s/assets/v1.36.6-amd64`.
   For ARM64 v1.36.6 check `grep -qx cloud out/guest/kernel` before
   packaging. A checkout without the artifact still builds the Alpine
   kernel for development. Both ARM64 v1.36.6 paths build the same
   musl userspace. Install LLVM for `llvm-readelf` and use Zig 0.14.1
   or 0.17.1. The root builder fetches the pinned Hadron Cloud v0.6.3
   layer from GHCR and seven pinned Alpine packages. On a version bump,
   verify the layer digest and package sources, run
   `scripts/guest/mirror-inputs.sh`, and update the executable hashes
   for both Zig versions. Check `llvm-readelf -l out/build/vk8s-guest`
   for `/lib/ld-musl-aarch64.so.1` and test the container backend too.
   AMD64 and other Kubernetes versions retain the Debian root.
   A staged artifact that fails verification stops
   the build. After a normal create, check the Linux version and DNS.
   In a separate smoke test create a node with `--cpus 4` and verify
   that `kubectl get nodes -o 'jsonpath={.items[0].status.capacity.cpu}'`
   reports four. Use plain create for the footprint benchmark.

   Check the guest compression line in the build output. ARM64 builds
   with a compatible kernel and sqfstar use `base=xz-1m roles=xz-1m`.
   Compatible AMD64 builds use `base=xz roles=xz-1m`.
   Without those capabilities the defaults are `base=zstd roles=zstd`.
   Record the codecs along with the tool versions for reproducible builds.
   For v1.36.6 ARM64 with XZ, check for `dns-layer.img`. The build reads
   the CoreDNS 1.14.2 layer from the local OCI export or fetches its pinned
   blob from Docker Hub. If Docker Hub is unavailable and there is no
   export, the build omits this optimization. Packaging verifies the
   decoded filesystem again. A macOS ARM64 host fetches this archive
   only on a cache miss for the exact layer, falling back to ordinary OCI
   unpacking on failure. It never mounts the archive as a VM disk.
2. Pack them and pin them: `scripts/release-assets.sh [DIR] ARCH`. This
   writes `out/release/<arch>/` (the archives, `SHA256SUMS`, `VERSION`,
   and copies of `LICENSE`, `NOTICE` and `THIRD_PARTY_LICENSES.md`)
   and `src/cli/manifest_<arch>.bend`. Commit the manifest. The generated
   `members()` binds each eligible unpacked file's size and SHA-256 to
   its archive name and SHA-256. On macOS, repacking the same inputs
   with the same tools omits the gzip timestamp so the packaging time
   alone cannot trigger a guest upgrade. The tar members still carry
   source modification times. The OpenSSL packer restores those times
   on its staged libraries after signing. When a pin
   changes (kernel, Kubernetes bundle, gVisor, kube-router, an image, a
   Debian package added), bring `THIRD_PARTY_LICENSES.md` up to date
   first: it states versions.
   arm64 only, on the Mac: `scripts/host-openssl.sh "$(brew --prefix
   openssl@3)/lib" out/release/arm64` writes `libssl.3.dylib.tgz` and
   `libcrypto.3.dylib.tgz` (install names relative, ad hoc signed;
   docs/ref/macos-tls.md) and prints archive hashes and unpacked file pins.
   Update `Manifest.host_darwin` and `Manifest.host_members` respectively
   in `src/cli/manifest.bend` and commit it with the manifest.
   Add OpenSSL's `LICENSE.txt` to the release notes or
   files. A Mac then needs no Homebrew.

   The Cloud artifact keeps its raw Image for QEMU. The ARM64 guest
   build verifies its embedded config and the matching module checksums,
   then packs it directly as XZ. The release manifest must record
   `# Direct XZ kernel`.

   For Alpine the ARM64 packer recognizes the EFI image from
   `v1.36.6-0c159773` by SHA-256. It verifies the uncompressed Linux
   Image and packs that payload as a single XZ stream with a 2 MiB
   dictionary. The packer verifies the result with a 3 MiB decoder
   limit. The original build directory keeps the EFI file.
   Other kernel hashes and AMD64 pass through unchanged.

   Both host build scripts apply bend-vmm `44883f8` in a temporary
   copy of the pinned package. Use these scripts for a release with
   an XZ kernel. Direct boot needs system liblzma 5 on macOS and
   `liblzma.so.5` on Linux. Check both hosts before publishing.
   A new kernel pin requires a fresh comparison of the EFI payload
   and direct boot before updating `scripts/guest/release-kernel.py`.

   During installation vk8s looks for matching kernels, root and role
   disks and Mac libraries in earlier release directories. It attempts
   a copy-on-write clone into private staging and verifies the staged
   bytes before installation. macOS can fall back to a normal copy.
   Linux requires reflink support for reuse. Otherwise vk8s downloads
   and verifies the archive as usual. Rollback files have independent
   inodes. The writable disk template and initramfs always take the
   archive path.
3. From that commit, build each binary of the arch:
   - `vk8s-darwin-arm64`: `scripts/build-mac.sh` on the Mac (ad-hoc signed
     with the Hypervisor entitlement).
   - `vk8s-linux-arm64`: `scripts/build-linux.sh out/vk8s-linux-arm64
     aarch64` on Linux arm64 (or CI job `linux-build`).
   - `vk8s-linux-amd64`: `scripts/build-linux.sh out/vk8s-linux-amd64
     x86_64` on Linux x86_64.
4. Add each binary: `scripts/release-assets.sh --binary OS FILE ARCH`, for
   example `scripts/release-assets.sh --binary linux out/vk8s-linux-arm64
   arm64`. It checks the file's header (ELF or Mach-O, the arch), checks
   that the tree's manifest pins `out/release/<arch>/VERSION`, copies the
   file to `out/release/<arch>/vk8s-<os>-<arch>` and adds its SHA-256 to
   `SHA256SUMS`.
5. Test from the files: with no local assets of that version, the binary
   fetches the archives, checks each SHA-256 and creates a cluster.
   For a packaging change at the same Kubernetes version, run the
   single-VM upgrade and rollback check on a test host with free
   isolation ports and a previous host build outside the installed path.

   ```sh
   tests/guest_upgrade.sh /path/to/previous/vk8s out/release/arm64
   ```

   The previous binary downloads its published guest. The new binary
   reads the staged archives through a local release URL, checks their
   hashes and upgrades the same isolated cluster. The test checks the
   recorded asset paths and confirms that each new VMM process attached
   the expected read-only base, node and control-plane disks. It also
   checks the API version, node readiness, CoreDNS, ConfigMap identity
   and writes across both transitions. It deletes the test cluster
   and stops its cache on exit. This is a compatibility check only.
   Use the published URL for production footprint measurements.
6. The maintainer creates the release named by `VERSION` and uploads
   `out/release/<arch>/*`, for example
   `gh release create "$(cat out/release/arm64/VERSION)" out/release/arm64/*`.
   Then record it in docs/STATUS.md and update the install lines in
   README.md.
7. After publishing the macOS ARM64 release, refresh the
   [README footprint and K3s comparison](../README.md#how-light-it-is).
   Use the published binary and pinned downloads in a fresh isolated
   home. Keep the default sleep policy and check that the cluster stays
   awake throughout the sample. With `scripts/bench/lightest.sh`, run
   `vk8s`, `lima-k3s-tuned`, `lima-k3s` and `kiac-k3s` one at a time
   on the same Mac. Pass `2 10` to each for two minutes of settling
   and ten minutes of measurement. Repeat three times and report
   medians. Report idle disk after the pinned downloads finish. Label
   the pre-create size separately because vk8s fetches assets on first
   use. Record versions, settings, per-pass results and limitations
   in a new report alongside [round one](ref/bench-round1.md). Link it
   from the README and revisit the explanation of any differences.
   Keep the earlier table dated and intact until the new comparison is
   complete.
