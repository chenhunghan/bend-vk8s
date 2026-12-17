#!/usr/bin/env bash
# Check one macOS ARM64 kernel + matching module set against a shared node.
# Run once per sample. Only the scratch initramfs gets a different PID 1.
set -euo pipefail
if [[ $# != 5 && $# != 6 ]]; then
  echo "usage: $0 VK8S KERNEL VK8S.CPIO BASE.IMG NODE.IMG [CPUS]" >&2
  exit 2
fi
cpus=${6:-1}
[[ $cpus =~ ^[1-9][0-9]?$ && $cpus -le 64 ]] || exit 2
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
codesign --verify "$1"
mkdir "$work/share"
echo check >"$work/share/check"
sed '/^  \$bb umount \/sys/,$d' "$here/../guest/stage0.sh" >"$work/measure"
cat >>"$work/measure" <<'GUEST'
fi
fail() {
  echo "FAILED $*"
  $bb poweroff -f
  exit 1
}
$bb uname -a
echo "CPUS $($bb grep -c '^processor' /proc/cpuinfo)"
$bb mkdir -p /assets /node /share /cgroup
$bb mount -t squashfs -o ro /dev/vda /assets || fail base
$bb mount -t squashfs -o ro /dev/vdb /node || fail node
n=0
while read -r m; do
  [ -n "$m" ] || continue
  $bb insmod "$m" || fail "$m"
  n=$((n+1))
done </etc/vk8s/modules
echo "MODULES $n"
$bb mount -t cgroup2 none /cgroup || fail cgroup
$bb cat /cgroup/cgroup.controllers
$bb mount -t 9p -o trans=virtio,version=9p2000.L,ro share /share || fail 9p
[ "$($bb cat /share/check)" = check ] || fail share
echo 2 >/sys/module/page_reporting/parameters/page_reporting_order || fail order
$bb cat /sys/module/page_reporting/parameters/page_reporting_order || fail balloon
$bb grep -E '^(MemTotal|MemFree|MemAvailable|Slab|Cached):' /proc/meminfo
/usr/sbin/iptables -V || fail iptables
GOMAXPROCS=1 GOGC=50 GOMEMLIMIT=64MiB /node/kubelet --version || fail kubelet
echo window start
$bb sleep 11
echo PROBE-OK
$bb poweroff -f
GUEST
sh -n "$work/measure"
chmod +x "$work/measure"
cat "$3" >"$work/init.cpio"
(cd "$work" && printf 'measure\n' | cpio -o -H newc) >>"$work/init.cpio"
python3 "$here/window/observe.py" perl -e 'alarm 30; exec @ARGV or die $!' -- "$1" vmm \
  --mem 256 --cpus "$cpus" --kernel "$2" --balloon free-page-reporting \
  --share "$work/share,quota=1048576" --disk "$4:ro,$5:ro" --initrd "$work/init.cpio" \
  --cmdline 'console=ttyAMA0 rdinit=/measure quiet panic=1' </dev/null 2>&1 | tee "$work/console"
grep -q '^PROBE-OK' "$work/console"
grep -Eq "^CPUS $cpus[[:space:]]*$" "$work/console"
grep -q 'stopped (0)' "$work/console"
if grep -q 'stage0: insmod .* failed' "$work/console"; then exit 1; fi
