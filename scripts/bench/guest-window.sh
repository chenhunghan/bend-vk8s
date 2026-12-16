#!/usr/bin/env bash
# Boot one small VM at a time with a private initramfs and read-only disks.
# Requires a signed ARM64 vk8s with the matching kernel and shared node image.
set -euo pipefail
if [[ $# != 5 ]]; then
  echo "usage: $0 VK8S KERNEL VK8S.CPIO BASE.IMG NODE.IMG" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -p 1 -trimpath -ldflags='-s -w' \
  -o "$work/probe" "$here/window/probe_linux_arm64.go"
# Reuse the normal early module setup and read-ahead policy only.
sed '/^  \$bb umount \/sys/,$d' "$here/../guest/stage0.sh" >"$work/measure"
cat >>"$work/measure" <<'GUEST'
fi
$bb mkdir -p /assets /node
$bb mount -t debugfs debugfs /sys/kernel/debug &&
$bb mount -t squashfs -o ro /dev/vda /assets &&
$bb mount -t squashfs -o ro /dev/vdb /node &&
$bb insmod /lib/modules/virtio_balloon.ko &&
echo 2 >/sys/module/page_reporting/parameters/page_reporting_order &&
GOMAXPROCS=1 GOGC=50 GOMEMLIMIT=96MiB /probe
$bb poweroff -f
GUEST
sh -n "$work/measure"
chmod +x "$work/measure"
cat "$3" >"$work/init.cpio"
(cd "$work" && printf 'measure\nprobe\n' | cpio -o -H newc) >>"$work/init.cpio"
for bytes in 65536 16384 4096 4096 16384 65536; do
  python3 "$here/window/observe.py" perl -e 'alarm 30; exec @ARGV or die $!' -- "$1" vmm \
    --balloon free-page-reporting --mem 512 --cpus 1 --kernel "$2" --disk "$4:ro,$5:ro" \
    --initrd "$work/init.cpio" \
    --cmdline "console=ttyAMA0 rdinit=/measure quiet panic=1 WINDOW=$bytes" \
    </dev/null 2>&1 | tee "$work/console"
  grep -q '^WINDOW-OK' "$work/console"
  grep -q 'stopped (0)' "$work/console"
done
