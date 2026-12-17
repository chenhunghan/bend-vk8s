#!/usr/bin/env bash
# Packs the guest's boot files from built inputs (scripts/guest/build.sh
# makes them; tests/guest_image.sh runs this on fakes):
#   vk8s.cpio   the initramfs, which stays in RAM in every VM: only what
#               stage 0 needs to mount the assets disk. Stage 0 (/init),
#               busybox, the virtio and squashfs modules (modules.early.txt),
#               small files under /etc/vk8s, and symlinks into /assets.
#   assets.img  the read-only assets disk (/dev/vda), squashfs (zstd by default,
#               scripts/guest/mksqfs.sh): the Kubernetes
#               binaries at its root (PID 1 mounts it at /var/lib/vcluster/bin)
#               and the guest root under guest/: vk8s-guest (host/
#               init.bend, dynamic libc) and sbin/vk8s-init, PID 1, a
#               relative link to it, the guest root (libc, libssl,
#               iptables, conntrack), the other kernel modules and the CA
#               roots. PID 1 is the same binary: stage 0 mounts the disk
#               before switch_root, so its loader and libraries are there.
#               Stage 0 mounts it at /assets, so /assets/guest/... is where
#               the initramfs links point. build.sh passes an empty
#               ASSETS_BIN: the disk is then base.img, the guest root
#               alone, and the binaries go on the role set disks
#               (mksets.sh; docs/ref/footprint-decisions.md D1).
#
# ARCH=amd64 adds the x86 module list (modules.amd64.txt: what bend-vmm's
# x86_64 machine needs loaded) to modules.txt; other values, or none, pack
# arm64.
#
# usage: pack.sh KERNEL_ROOT ROOT_TAR GUEST_BIN BUSYBOX CACERT ASSETS_BIN OUT_CPIO OUT_IMG
# Needs python3 and sqfstar (squashfs-tools 4.6+: brew install squashfs;
# $SQFSTAR overrides it). VK8S_BASE_COMPRESSION selects the base codec
# (see build.sh). XZ also needs unsquashfs for read-back.
set -euo pipefail
[ $# = 8 ] || { sed -n 's/^# usage: //p' "$0"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
k=$1 userland=$2 gbin=$3 bb=$4 ca=$5 a=$6 cpio=$7 img=$8
mnt=/assets/guest
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
root=$w/root guest=$w/guest
mkdir -p "$root/etc/vk8s" "$guest/sbin" "$guest/usr/sbin" "$guest/etc/ssl/certs"
# stage 0 loads these from the initramfs; PID 1 loads the rest (its
# Modules step, /etc/vk8s/modules) from the disk through /lib/modules
python3 "$here/modules.py" "$k" "$root/boot/modules" /boot/modules "$root/etc/vk8s/modules.early" \
  $(cat "$here/modules.early.txt")
late=$(cat "$here/modules.txt")
case ${ARCH:-} in amd64|x86_64) late="$late $(cat "$here/modules.amd64.txt")" ;; esac
python3 "$here/modules.py" "$k" "$guest/usr/lib/modules" /lib/modules "$root/etc/vk8s/modules" \
  --after "$root/etc/vk8s/modules.early" $late
# CA roots for image pulls
cp "$ca" "$guest/etc/ssl/certs/ca-certificates.crt"
for t in iptables iptables-save iptables-restore ip6tables ip6tables-save ip6tables-restore; do
  ln -sfn xtables-nft-multi "$guest/usr/sbin/$t"
done
# PID 1 (/sbin/vk8s-init: stage 0, src/guest/container.bend) is the one
# guest binary, through a relative link that resolves wherever the disk is
# mounted
ln -sfn ../usr/bin/vk8s-guest "$guest/sbin/vk8s-init"
python3 "$here/mkinitramfs.py" "$w/guest.tar" "$userland" "$guest" "$gbin:/usr/bin/vk8s-guest"
python3 "$here/links.py" "$w/guest.tar" "$root" "$mnt"
python3 "$here/mkinitramfs.py" "$cpio" "$root" "$here/stage0.sh:/init" "$here/flannel.yaml:/etc/vk8s/flannel.yaml" "$bb:/bin/busybox"
# the assets disk: the binaries, then the guest root under guest/
"$here/mksqfs.sh" "$img" "$a" "$w/guest.tar"
echo "assets disk: $(du -sk "$a" | cut -f1) KiB of binaries and $(du -sk "$w/guest.tar" | cut -f1) KiB of guest root" \
  "in $(( $(wc -c < "$img") / 1024 )) KiB of squashfs"
ls -l "$cpio" "$img"
