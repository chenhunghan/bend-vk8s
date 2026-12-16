#!/usr/bin/env bash
# Compare two builds of the same ARM64 multicall version, one VM at a time.
set -euo pipefail
if [[ $# != 6 ]]; then
  echo "usage: $0 VK8S KERNEL VK8S.CPIO BASE.IMG CONTROL.NODE.IMG TRIAL.NODE.IMG" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed '/^  \$bb umount \/sys/,$d' "$here/../guest/stage0.sh" >"$work/measure"
cat >>"$work/measure" <<'GUEST'
fi
fail() {
  echo "measurement failed at $cmd"
  $bb poweroff -f
  exit 1
}
cmd=mount
$bb mkdir -p /assets /node
$bb mount -t squashfs -o ro /dev/vda /assets || fail
$bb mount -t squashfs -o ro /dev/vdb /node || fail
export GOMAXPROCS=1 GOGC=50 GOMEMLIMIT=128MiB
for cmd in kubelet kubeadm kube-apiserver kube-controller-manager kube-scheduler kubectl kube-proxy kube-router; do
  $bb ln -s /node/kubelet "/$cmd" || fail
  GODEBUG=inittrace=1 "/$cmd" --help >/help 2>/trace || fail
  # kube-router writes help to stderr alongside Go's initialization trace.
  > /err
  $bb awk -v cmd="$cmd" '
    /^init .* bytes, [0-9]+ allocs$/ {
      bytes += $(NF-3)
      allocs += $(NF-1)
      count++
      next
    }
    {print >"/err"}
    END {
      if (!count || !bytes || !allocs) exit 1
      print "INIT",cmd,count,bytes,allocs
    }' /trace || fail
  [ -s /help ] || [ -s /err ] || fail
  stdout=$($bb sha256sum /help) || fail
  stderr=$($bb sha256sum /err) || fail
  echo "HELP $cmd ${stdout%% *} ${stderr%% *}"
done
echo INIT-OK
$bb poweroff -f
GUEST
sh -n "$work/measure"
chmod +x "$work/measure"
cat "$3" >"$work/init.cpio"
(cd "$work" && printf 'measure\n' | cpio -o -H newc) >>"$work/init.cpio"
echo 'INIT command packages bytes allocations'
for run in control trial; do
  disk=$5
  if [[ $run == trial ]]; then disk=$6; fi
  echo "$run"
  perl -e 'alarm 35; exec @ARGV or die $!' -- "$1" vmm \
    --mem 384 --cpus 1 --kernel "$2" --disk "$4:ro,$disk:ro" \
    --initrd "$work/init.cpio" --cmdline 'console=ttyAMA0 rdinit=/measure quiet panic=1' \
    </dev/null 2>&1 | tee "$work/console"
  grep -q '^INIT-OK' "$work/console"
  grep -q 'stopped (0)' "$work/console"
  grep '^HELP ' "$work/console" >"$work/$run"
  [[ $(wc -l <"$work/$run") -eq 8 ]]
done
diff -u "$work/control" "$work/trial"
