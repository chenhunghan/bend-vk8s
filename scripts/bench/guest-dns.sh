#!/usr/bin/env bash
# Run once per sample. With a seventh argument use the original DNS image.
set -euo pipefail
if [[ $# != 6 && $# != 7 ]]; then
  echo "usage: $0 VK8S KERNEL VK8S.CPIO BASE.IMG NODE.IMG CONTROL.IMG [STOCK.DNS.IMG]" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
codesign --verify "$1"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -p 1 -trimpath -ldflags='-s -w' \
  -o "$work/probe" "$here/window/dns/probe_linux_arm64.go"
sed '/^  \$bb umount \/sys/,$d' "$here/../guest/stage0.sh" >"$work/measure"
cat >>"$work/measure" <<'GUEST'
fi
fail() {
  for f in store.log api.log dns.log; do
    if [ -f "$f" ]; then $bb tail -10 "$f"; fi
  done
  echo DNS-WINDOW-FAILED
  $bb poweroff -f
  exit 1
}
$bb mkdir -p /node /control /assets /stock /tmp /var/lib/vcluster || fail
$bb mount -t squashfs -o ro /dev/vda /assets || fail
$bb mount -t squashfs -o ro /dev/vdb /node || fail
$bb mount -t squashfs -o ro /dev/vdc /control || fail
# Include the normal late modules, especially virtio-rng before key generation.
while read -r module; do
  [ -z "$module" ] || $bb insmod "$module" || fail
done </etc/vk8s/modules || fail
echo 2 >/sys/module/page_reporting/parameters/page_reporting_order || fail
$bb ip link set lo up || fail
export GOMAXPROCS=1 GOGC=50 HOME=/tmp
cd /tmp || fail
$bb ln -s /node/kubelet kube-apiserver || fail
set -- /node/kubelet /control/kine
case "$dns_probe" in
  stock)
    $bb mount -t squashfs -o ro /dev/vdd /stock || fail
    $bb ln -s /stock/coredns coredns || fail
    set -- "$@" /stock/coredns ;;
  shared) $bb ln -s /node/kubelet coredns || fail ;;
  *) fail ;;
esac
/probe || fail
# The API server shares a client only for the exact local Kine endpoint.
socket=/var/lib/vcluster/kine.sock
GOMEMLIMIT=128MiB /control/kine --listen-address="unix://$socket" \
  --metrics-bind-address=127.0.0.1:2381 \
  --endpoint='sqlite:///tmp/state.db?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate' >store.log 2>&1 &
i=0
while [ ! -S "$socket" ] && [ "$i" -lt 6 ]; do $bb sleep 1; i=$((i+1)); done
[ -S "$socket" ] || fail
GOMEMLIMIT=640MiB ./kube-apiserver --bind-address=127.0.0.1 --advertise-address=127.0.0.1 \
  --secure-port=6443 --service-cluster-ip-range=10.96.0.0/12 --etcd-servers="unix://$socket" \
  --service-account-issuer=https://kubernetes.default.svc.cluster.local \
  --service-account-signing-key-file=key --service-account-key-file=pub \
  --client-ca-file=ca.crt --tls-cert-file=cert --tls-private-key-file=key \
  --authorization-mode=Node,RBAC --anonymous-auth=false --watch-cache=false \
  --endpoint-reconciler-type=none --feature-gates=UnknownVersionInteroperabilityProxy=false,APIServerIdentity=false >api.log 2>&1 &
echo '.:1053 {
  bind 127.0.0.1
  kubernetes cluster.local {
    endpoint https://127.0.0.1:6443
    tls /tmp/cert /tmp/key /tmp/ca.crt
    pods insecure
  }
}' >Corefile
GOMEMLIMIT=128MiB ./coredns -conf /tmp/Corefile >dns.log 2>&1 &
/probe "$@" || fail
echo "Kine socket entries: $($bb grep -Fc "$socket" /proc/net/unix)"
$bb poweroff -f
GUEST
sh -n "$work/measure"
chmod +x "$work/measure"
cat "$3" >"$work/init.cpio"
(cd "$work" && printf 'measure\nprobe\n' | cpio -o -H newc) >>"$work/init.cpio"
disks="$4:ro,$5:ro,$6:ro"
mode=shared
if [[ $# == 7 ]]; then
  disks+=",$7:ro"
  mode=stock
fi
python3 "$here/window/observe.py" perl -e 'alarm 60; exec @ARGV or die $!' -- "$1" vmm \
  --mem 512 --balloon free-page-reporting --cpus 1 --kernel "$2" \
  --disk "$disks" --initrd "$work/init.cpio" \
  --cmdline "console=ttyAMA0 rdinit=/measure quiet panic=1 dns_probe=$mode" \
  </dev/null 2>&1 | tee "$work/console"
grep -q '^DNS-WINDOW-OK' "$work/console"
grep -q 'stopped (0)' "$work/console"
