#!/usr/bin/env bash
# Builds the control-plane VM's boot files for one arch under out/guest
# (arm64) or out/guest-amd64 (amd64):
#   Image        The staged ARM64 kernel-cloud-arm64 artifact (direct XZ)
#                for v1.36.6 releases. Without it, Alpine's linux-virt
#                kernel: on arm64 the EFI zboot
#                with its gzip payload, on amd64 its bzImage; with
#                VK8S_KERNEL=16k (arm64 only), a gzip Image of the same
#                version with 16 KiB pages (scripts/guest/kernel.sh,
#                footprint M5), from VK8S_KERNEL_DIR (default
#                out/build/kernel16k) when it holds one, for example the
#                kernel16k artifact of CI (unpack it with unzip -n on
#                macOS; see footprint M5)
#   vk8s.cpio    initramfs (stays in RAM): stage 0, busybox, the virtio and
#                squashfs modules, symlinks into the base disk (pack.sh)
#   base.img     squashfs, read-only, every VM's /dev/vda: under
#                guest/, vk8s-guest (host/init.bend; also PID 1 through
#                the link sbin/vk8s-init), libc, libssl, iptables, the
#                other modules, the CA roots
#   <set>.img    one squashfs disk per role set of the Kubernetes binaries
#                (out/assets/<ver>/bin, or <ver>-amd64; scripts/guest/
#                sets.txt, mksets.sh): node, control-plane, classic,
#                images (docs/ref/footprint-decisions.md D1), and the
#                optional gvisor and etcd sets (docs/GOAL.md section 11)
#   data.img     the data disk template, sparse ext4
# On ARM64 and AMD64 with matching kernel and tools, use xz-1m roles and
# an xz-1m base on ARM64 or xz on AMD64. Otherwise default to zstd.
# VK8S_ROLE_COMPRESSION=xz-64k, xz or xz-1m builds smaller role images
# with slower decompression (64 KiB, 256 KiB or 1 MiB blocks respectively).
# VK8S_BASE_COMPRESSION accepts the same choices independently for base.img.
# XZ requires sqfstar and unsquashfs with the target BCJ filter
# and a guest kernel with SquashFS XZ and the corresponding XZ decoder.
# ARCH picks the arch: arm64/aarch64 or amd64/x86_64 (default uname -m).
# scripts/guest/fetch-assets.sh with the same ARCH fetches the binaries.
# Needs: bend, zig, llvm-readelf (ARM64 v1.36.6), python3, curl,
# squashfs-tools 4.6+ (brew install
# squashfs: sqfstar and unsquashfs) and e2fsprogs for the data disk (brew install e2fsprogs).
# Every downloaded input is pinned by SHA-256 (scripts/guest/pins.sh,
# scripts/guest/hadron-userspace.py and scripts/guest/debs.lock), and a
# cached one whose pin changed is fetched again.
set -euo pipefail
cd "$(dirname "$0")/../.."
. scripts/guest/pins.sh
K8S=${K8S:-v1.36.6}
case ${ARCH:-$(uname -m)} in
  arm64|aarch64) arch=arm64 zarch=aarch64 sfx="" ;;
  amd64|x86_64) arch=amd64 zarch=x86_64 sfx=-amd64 ;;
  *) echo "build.sh: unknown arch ${ARCH:-$(uname -m)} (arm64 or amd64)" >&2; exit 2 ;;
esac
export ARCH=$arch
out=out/guest$sfx; mkdir -p "$out" out/build
k=out/build/kernel$sfx
cloud=out/build/kernel-cloud-arm64
using_cloud=no
if [ "$arch:$K8S" = arm64:v1.36.6 ] && [ -z "${VK8S_KERNEL:-}" ] && [ -d "$cloud" ]; then
  using_cloud=yes
  k=$cloud
  # Invalidate any previous release marker until the entire set is installed.
  # A marker also forces Alpine to replace the Image if the next build switches.
  echo pending > "$out/kernel"
  python3 scripts/guest/cloud-kernel.py install "$k" "$out/Image"
elif [ "${VK8S_KERNEL:-alpine}" = 16k ]; then
  [ "$arch" = arm64 ] || { echo "build.sh: VK8S_KERNEL=16k is arm64 only" >&2; exit 2; }
  k=${VK8S_KERNEL_DIR:-out/build/kernel16k}
  [ -f "$k/Image" ] && [ -d "$k/lib/modules" ] || scripts/guest/kernel.sh "$k"
  python3 scripts/guest/install-kernel.py "$k/Image" "$out/Image"
  echo 16k > "$out/kernel"
elif [ ! -f "$out/Image" ] || [ ! -d "$k/lib/modules" ] || [ -f "$out/kernel" ] \
  || [ "$(cat "$k/apk" 2>/dev/null)" != "$(alpine_pin "$zarch" linux-virt)" ]; then
  scripts/guest/alpine-kernel.sh "$k" "$arch"
  rm -f "$out/Image"; cp "$k/Image" "$out/Image"
  rm -f "$out/kernel"
fi
# busybox, static: $BUSYBOX_BIN, else bend-vmm's (arm64), else Alpine's
# busybox-static package for this arch (the one bend-vmm's guest uses),
# pinned in pins.sh ($ALPINE, else our mirror release); $bb.apk records
# the pin it came from
bb=${BUSYBOX_BIN:-}
if [ -z "$bb" ] && [ "$arch" = arm64 ] && [ -x "$HOME/bend-vmm/out/guest/busybox" ]; then bb=$HOME/bend-vmm/out/guest/busybox; fi
if [ -z "$bb" ]; then
  bb=out/build/busybox$sfx
  pin=$(alpine_pin "$zarch" busybox-static)
  if [ ! -x "$bb" ] || [ "$(cat "$bb.apk" 2>/dev/null)" != "$pin" ]; then
    read -r apk sum <<<"$pin"
    t=$(mktemp -d)
    alpine_get "$zarch" busybox-static "$t/bb.apk"
    tar -xzf "$t/bb.apk" -C "$t" 2>/dev/null || true
    cp "$t/bin/busybox.static" "$bb.new" && chmod 755 "$bb.new" && mv "$bb.new" "$bb"
    echo "$pin" > "$bb.apk"
    rm -rf "$t"
    echo "busybox: $apk"
  fi
fi
[ -x "$bb" ] || { echo "need a static $arch busybox at \$BUSYBOX_BIN"; exit 1; }
# PID 1 loads OpenSSL from the same root as the role binaries. Keep
# the ARM64 selection in sync with Multi.supported in src/guest/multicall.bend.
scripts/lib/bend.sh host/init.bend -o out/build/init.c
target=$(guest_target "$arch" "$K8S")
if [[ $target == *-musl ]]; then
  root=out/build/hadron-root.tar
  scripts/guest/hadron-root.sh "$root"
  python3 scripts/compact-bend.py --guest out/build/init.c "out/build/vk8s-guest$sfx" "$target"
  # A static build cannot load libssl. A non-PIC build can fault in
  # libc before PID 1 has a chance to write its first log line.
  elf=$(llvm-readelf -l -d -r "out/build/vk8s-guest$sfx")
  if ! grep -Fq '/lib/ld-musl-aarch64.so.1' <<<"$elf" ||
     ! grep -Eq 'NEEDED.*\[libc\.so\]' <<<"$elf" ||
     grep -q R_AARCH64_COPY <<<"$elf"; then
    echo "build.sh: expected a dynamic musl guest without copy relocations" >&2
    exit 1
  fi
else
  # Split the generated CPU code into serial size-optimized compilations.
  # The single-unit build remains available for debugging.
  if [ "${VK8S_SMALL_BUILD:-1}" = 1 ]; then
    python3 scripts/compact-bend.py --guest out/build/init.c "out/build/vk8s-guest$sfx" "$target"
  else
    zig cc -target "$target" -O2 -w -s out/build/init.c -lm -ldl -lpthread -o "out/build/vk8s-guest$sfx"
  fi
  # glibc runtime (vk8s-guest's libssl) and the iptables/conntrack userland,
  # each .deb pinned by scripts/guest/debs.lock
  root=out/build/debroot$sfx.tar
  [ -f "$root" ] && [ "$root" -nt scripts/guest/debs.py ] \
    && [ "$root" -nt scripts/guest/debs.txt ] && [ "$root" -nt scripts/guest/debs.lock ] \
    || DEB_ARCH=$arch VK8S_INPUTS_MIRROR=$INPUTS_MIRROR python3 scripts/guest/debs.py "$root" $(cat scripts/guest/debs.txt)
fi
# CA roots for image pulls (Mozilla's bundle, as curl.se publishes it),
# the dated file of pins.sh, from curl.se ($CACERT_URL), else our mirror
# release
pin_get "${CACERT_URL:-https://curl.se/ca}/$CACERT_FILE" out/build/cacert.pem "$CACERT_SHA256" "$INPUTS_MIRROR/$CACERT_FILE"
# the initramfs (only what mounts the base disk) and the base disk (the
# guest root under guest/, no Kubernetes binaries): pack.sh; then one disk
# per role set of the Kubernetes binaries: mksets.sh
a=out/assets/$K8S$sfx/bin
# Every pinned binary fetch-assets.sh puts in $a must be there: mksets.sh
# skips an absent entry, and a set without, say, kube-router boots nodes
# that enforce no NetworkPolicy. Only the images set is optional
# (scripts/guest/images.sh makes it, after fetch-assets.sh).
missing=$(awk '!/^#/ && NF && $1 != "images" { for (i = 2; i <= NF; i++) print $i }' scripts/guest/sets.txt |
  while read -r e; do [ -e "$a/$e" ] || echo "$e"; done)
if [ -n "$missing" ]; then
  echo "build.sh: $a lacks pinned assets: $(tr "\n" " " <<<"$missing")" >&2
  echo "build.sh: run ARCH=$arch scripts/guest/fetch-assets.sh first" >&2
  exit 1
fi
. scripts/guest/compression.sh
guest_compression_defaults "$k"
echo "guest compression: base=$VK8S_BASE_COMPRESSION roles=$VK8S_ROLE_COMPRESSION"
empty=out/build/empty-bin; rm -rf "$empty"; mkdir -p "$empty"
scripts/guest/pack.sh "$k" "$root" "out/build/vk8s-guest$sfx" "$bb" \
  out/build/cacert.pem "$empty" "$out/vk8s.cpio" "$out/base-$K8S.img"
scripts/guest/mksets.sh "$a" "$out/sets-$K8S" "$K8S"
# Optional layer cache entry, never attached as a role disk.
dns="$a/images/docker.io_coredns_coredns_1.14.2.tar"
rm -f "$out/sets-$K8S/dns-layer.img"
if [ "$arch:$K8S:$VK8S_ROLE_COMPRESSION" = arm64:v1.36.6:xz-1m ] &&
   guest_can_use_xz "$k"; then
  scripts/guest/dns-layer.sh "$dns" "$out/sets-$K8S/dns-layer.img"
fi
ls -la "$out" "$out/sets-$K8S"
# Refresh a cached build template when its format changes. Existing
# clusters have their own clones and keep their original filesystems.
if [ ! -f "$out/data.img" ] || [ scripts/guest/data-template.sh -nt "$out/data.img" ]; then
  scripts/guest/data-template.sh "$out/data.img.$$"
  mv -f "$out/data.img.$$" "$out/data.img"
fi
# install for the CLI (VK8S_ASSETS defaults to ~/.vk8s/assets/<ver>, or
# <ver>-amd64)
dst=${VK8S_ASSETS:-$HOME/.vk8s/assets/$K8S$sfx}
mkdir -p "$dst"
# a copy-on-write copy where the file system can: APFS clone (cp -c) on
# macOS, reflink (else a sparse copy) with GNU cp
clone() { cp -c "$1" "$2" 2>/dev/null || cp --reflink=auto --sparse=always "$1" "$2"; }
# unlink before copying: a running VM keeps the old files it has open
for f in Image vk8s.cpio data.img; do rm -f "$dst/$f"; clone "$out/$f" "$dst/$f"; done
rm -f "$dst/base.img"; clone "$out/base-$K8S.img" "$dst/base.img"
for s in $(awk '!/^#/ && NF { print $1 }' scripts/guest/sets.txt) dns-layer; do
  rm -f "$dst/$s.img"
  if [ -f "$out/sets-$K8S/$s.img" ]; then clone "$out/sets-$K8S/$s.img" "$dst/$s.img"; fi
done
# the single assets disk of earlier builds: a dir with base.img is per-role
rm -f "$dst/assets.img"
if [ "$using_cloud" = yes ]; then echo cloud > "$out/kernel"; fi
echo "assets installed in $dst"; ls -l "$dst"
